# Design Document

## Overview

This design replaces the `ingress-nginx` Helm release in the iotropolis home-lab cluster with Traefik v3 acting as a Kubernetes Gateway API controller. The cluster is a single-node MicroK8s ARM64 instance (Raspberry Pi 5) managed entirely through Terraform modules.

The migration preserves the configured external IP (`192.168.1.251` in `env.tfvars`), cert-manager DNS-01 TLS provisioning, MetalLB load-balancing, and all five HTTPS services (Home Assistant, Nextcloud, Zigbee2MQTT, Grafana, Uptime Kuma). What changes is the routing layer: Kubernetes `Ingress` objects and nginx-specific annotations are replaced with standard `Gateway`, `GatewayClass`, and `HTTPRoute` resources.

**Why Traefik v3:**
- Native, production-ready Gateway API v1 support (since v3.1); passes 100% of SIG-Network core conformance tests.
- Operates entirely at the proxy layer — does not touch the CNI (Calico) or require kernel-level changes.
- Official Helm chart auto-creates the `GatewayClass` and manages RBAC when `kubernetesGateway.enabled=true`.
- No body-size limit by default, making the Nextcloud `proxy-body-size: 0` annotation redundant without any extra configuration.
- ARM64 images are available in the official Docker Hub repository.

**Key sources:**
- [Traefik v3 Gateway API provider documentation](https://doc.traefik.io/traefik/v3.4/providers/kubernetes-gateway/)
- [Getting started with Gateway API and Traefik](https://traefik.io/blog/getting-started-with-kubernetes-gateway-api-and-traefik)
- [Traefik Helm chart (traefik/traefik-helm-chart)](https://github.com/traefik/traefik-helm-chart)

---

## Architecture

```mermaid
flowchart TD
    Internet["Internet / LAN client"]
    CF["Cloudflare edge\n(mTLS enforcement)"]
    MetalLB["MetalLB L2\n192.168.1.251"]
    TK["Traefik v3 Pod\n(namespace: traefik)\nports 8000/8443 internal\n→ 80/443 external via Service"]
    GW["Gateway resource\n(namespace: traefik)\nlisteners: HTTP:8000, HTTPS:8443"]
    GC["GatewayClass: traefik\n(cluster-scoped)"]
    CM["cert-manager\n(namespace: cert-manager)\nClusterIssuer: letsencrypt-dns-issuer"]
    TLS["TLS Secrets\n(namespace: traefik)\none wildcard: iotropolis-wildcard-tls"]

    HASS["Home Assistant\nNamespace: hass\nHTTPRoute → hass:8080"]
    NC["Nextcloud\nNamespace: nextcloud\nHTTPRoute → nextcloud:80"]
    Z2M["Zigbee2MQTT\nNamespace: zigbee2mqtt\nHTTPRoute → zigbee2mqtt:8080"]
    GF["Grafana\nNamespace: grafana\nHTTPRoute → grafana:80"]
    UK["Uptime Kuma\nNamespace: uptime-kuma\nHTTPRoute → uptime-kuma:3001"]

    Internet --> CF
    CF --> MetalLB
    MetalLB --> TK
    TK -- "watches" --> GW
    GW -- "gatewayClassName" --> GC
    GW -- "certificateRef" --> TLS
    CM -- "provisions" --> TLS
    GW -- "parentRef (AllowedRoutes: All)" --> HASS
    GW -- "parentRef (AllowedRoutes: All)" --> NC
    GW -- "parentRef (AllowedRoutes: All)" --> Z2M
    GW -- "parentRef (AllowedRoutes: All)" --> GF
    GW -- "parentRef (AllowedRoutes: All)" --> UK
```

### Traffic flow

1. A client request arrives at `192.168.1.251:80` or `:443`. MetalLB routes it to the Traefik Service, which forwards to the Traefik pod on internal port 8000 (HTTP) or 8443 (HTTPS).
2. Traefik watches the `Gateway` resource for listener configuration and all `HTTPRoute` resources cluster-wide for routing rules.
3. HTTP requests on port 8000 are caught by a redirect rule configured at the Traefik entrypoint level and returned as `301 → https://`.
4. HTTPS requests on port 8443 are TLS-terminated using the certificate loaded from the wildcard `TLS_Secret`, then forwarded to the matching service's `ClusterIP`.

---

## Components and Interfaces

### New module: `modules/traefik/`

This module replaces `modules/ingress/` entirely. It is responsible for:

- Installing Gateway API CRDs via `kubectl_manifest`
- Deploying the Traefik v3 Helm release (which creates the `GatewayClass`)
- Creating the shared `Gateway` resource
- Creating a wildcard `Certificate` resource (provisioned by cert-manager)
- Namespace management

It exposes one output consumed by all service modules:

```hcl
output "gateway_name"      { value = "traefik-gateway" }
output "gateway_namespace" { value = var.namespace }
```

Service modules use these outputs to populate the `parentRefs` field of their `HTTPRoute` resources.

### Modified modules (service modules)

Each of the five service modules — `homeassistant`, `nextcloud`, `zigbee2mqtt`, `grafana`, `uptime-kuma` — requires the following changes:

1. Remove the `ingress:` block from the Helm values (or set `ingress.enabled = false`).
2. Remove the `cert-manager.io/cluster-issuer` annotation and the `tls:` block from the Helm values.
3. Add a `kubectl_manifest` resource for the service's `HTTPRoute`.
4. Remove `module.ingress-nginx` from `depends_on`; add `module.traefik`.
5. Remove the `cluster_issuer` input variable (no longer needed; certificate is shared).

### Unchanged components

| Component | Change |
|---|---|
| MetalLB | None — `IPAddressPool` and `L2Advertisement` remain. |
| cert-manager | None — `ClusterIssuer` unchanged. |
| blackbox-exporter | None — probe targets unchanged. |
| prometheus | None — scrape config unchanged. |
| grafana (alerting) | Minor — LogQL namespace filter updated from `ingress-nginx` to `traefik`. |
| loki | None. |
| mqtt | None. |

---

## Data Models

### Gateway API CRD installation

The standard v1 channel CRD bundle is applied via a single `kubectl_manifest` resource pointing to the upstream release YAML. Because the Traefik Helm chart manages its own RBAC (ClusterRole, ClusterRoleBinding) automatically when `kubernetesGateway.enabled=true`, only the upstream CRDs require a separate `kubectl_manifest`.

```hcl
# modules/traefik/crds.tf
resource "kubectl_manifest" "gateway_api_crds" {
  yaml_body = data.http.gateway_api_crds.body

  # Lifecycle: prevent Terraform from attempting a destroy on CRDs
  # (destroying CRDs deletes all Gateway/HTTPRoute instances).
  lifecycle {
    prevent_destroy = true
  }
}

data "http" "gateway_api_crds" {
  url = "https://github.com/kubernetes-sigs/gateway-api/releases/download/v1.2.1/standard-install.yaml"
}
```

> **Note:** Because the upstream CRD bundle is a multi-document YAML file, the `gavinbunney/kubectl` provider's `kubectl_manifest` resource handles multi-document YAML automatically. Alternatively, the bundle can be split into individual manifests or checked into the repository as a local file to remove the outbound HTTP dependency at apply time. The local-file approach is preferred for reproducibility.

### GatewayClass

The Traefik Helm chart creates the `GatewayClass` named `traefik` automatically when `gateway.create=true` (the default when `kubernetesGateway.enabled=true`). No additional `kubectl_manifest` is required for `GatewayClass`.

### Gateway resource

```hcl
# modules/traefik/gateway.tf
resource "kubectl_manifest" "gateway" {
  yaml_body = yamlencode({
    apiVersion = "gateway.networking.k8s.io/v1"
    kind       = "Gateway"
    metadata = {
      name      = "traefik-gateway"
      namespace = var.namespace
    }
    spec = {
      gatewayClassName = "traefik"
      listeners = [
        {
          name     = "web"
          port     = 8000       # Traefik internal HTTP entrypoint
          protocol = "HTTP"
          allowedRoutes = {
            namespaces = { from = "All" }
          }
        },
        {
          name     = "websecure"
          port     = 8443       # Traefik internal HTTPS entrypoint
          protocol = "HTTPS"
          tls = {
            mode = "Terminate"
            certificateRefs = [
              {
                kind      = "Secret"
                name      = "iotropolis-wildcard-tls"
                namespace = var.namespace
              }
            ]
          }
          allowedRoutes = {
            namespaces = { from = "All" }
          }
        }
      ]
    }
  })

  depends_on = [kubectl_manifest.gateway_api_crds, helm_release.traefik]
}
```

> **Port clarification:** The Traefik Helm chart maps the pod's internal ports (8000 for HTTP, 8443 for HTTPS) to the Service's external ports (80 and 443). `Gateway` listeners must reference the **pod** ports (8000/8443), not the external Service ports. This is a Traefik-specific behaviour confirmed in the community forum.

### Certificate resource (wildcard, shared)

```hcl
# modules/traefik/certificate.tf
resource "kubectl_manifest" "wildcard_cert" {
  yaml_body = yamlencode({
    apiVersion = "cert-manager.io/v1"
    kind       = "Certificate"
    metadata = {
      name      = "iotropolis-wildcard"
      namespace = var.namespace
    }
    spec = {
      secretName = "iotropolis-wildcard-tls"
      issuerRef = {
        name = var.cluster_issuer
        kind = "ClusterIssuer"
      }
      dnsNames = ["*.${var.root_domain}"]
    }
  })

  depends_on = [helm_release.traefik]
}
```

### HTTPRoute pattern (per service module)

Each service module adds one `kubectl_manifest` for its `HTTPRoute`. The pattern for Home Assistant is representative:

```hcl
# modules/homeassistant/httproute.tf
resource "kubectl_manifest" "hass_httproute" {
  yaml_body = yamlencode({
    apiVersion = "gateway.networking.k8s.io/v1"
    kind       = "HTTPRoute"
    metadata = {
      name      = "hass"
      namespace = var.namespace   # "hass"
    }
    spec = {
      parentRefs = [
        {
          name      = var.gateway_name        # "traefik-gateway"
          namespace = var.gateway_namespace   # "traefik"
          sectionName = "websecure"
        }
      ]
      hostnames = ["hass.${var.root_domain}"]
      rules = [
        {
          matches = [{ path = { type = "PathPrefix", value = "/" } }]
          backendRefs = [
            {
              name = "hass"
              port = 8080
            }
          ]
        }
      ]
    }
  })

  depends_on = [helm_release.hass]
}
```

### Traefik Helm values

```hcl
# modules/traefik/helm.tf (key values excerpt)
providers = {
  kubernetesIngress = { enabled = false }
  kubernetesGateway = { enabled = true }
}

gateway = {
  create          = true        # auto-creates GatewayClass "traefik"
  namespacePolicy = "All"
}

# Remap default entrypoints to standard ports 80/443
ports = {
  web = {
    port         = 8000
    exposedPort  = 80
    expose       = { default = true }
    # HTTP→HTTPS redirect at the entrypoint level
    redirections = {
      entryPoint = {
        to     = "websecure"
        scheme = "https"
      }
    }
  }
  websecure = {
    port        = 8443
    exposedPort = 443
    expose      = { default = true }
  }
}

service = {
  type = "LoadBalancer"
  spec = {
    externalTrafficPolicy = "Local"
    # MetalLB picks up 192.168.1.251 from the IPAddressPool automatically;
    # loadBalancerIP is not needed when MetalLB uses L2 with a /32 pool.
  }
}
```

### Variable changes in `main.tf` and `variables.tf`

| Old variable | New variable | Scope |
|---|---|---|
| `ingress_namespace` | `traefik_namespace` | `variables.tf`, `main.tf` |
| `ingress_release_name` | `traefik_release_name` | `variables.tf`, `main.tf` |

New input variables added to the `traefik` module:

```hcl
variable "namespace"      { default = "traefik" }
variable "release_name"   { default = "traefik" }
variable "cluster_issuer" { description = "Name of the cert-manager ClusterIssuer" }
variable "root_domain"    { description = "Root domain, e.g. example.com" }
variable "chart_version"  { default = "34.4.1" }   # pin chart
variable "image_tag"      { default = "v3.4.1" }    # pin image
```

New input variables added to each **service** module:

```hcl
variable "gateway_name"      { description = "Name of the shared Gateway resource" }
variable "gateway_namespace" { description = "Namespace of the shared Gateway resource" }
```

The `cluster_issuer` variable is **removed** from service module inputs because TLS is now handled centrally by the shared wildcard Certificate in the `traefik` module.

---

## Error Handling

### CRD prerequisite failure

The `kubectl_manifest` for the CRD bundle uses `depends_on = [data.http.gateway_api_crds]`. If the HTTP data source fails (network unavailable), Terraform will fail during plan/refresh with a descriptive HTTP error. As a mitigation, the CRD YAML should be committed to the repository as a local file (`modules/traefik/files/gateway-api-crds-v1.2.1.yaml`) and loaded via `file()`. This eliminates the runtime network dependency and satisfies Requirement 1.2 by making Terraform fail explicitly (resource not found on disk) rather than silently skipping.

### HTTPRoute cross-namespace reference

The `Gateway` must set `allowedRoutes.namespaces.from = "All"` on both listeners. Without this, Traefik rejects `HTTPRoute` resources from service namespaces and the route never reaches `Accepted=True`. Service modules must include `namespace` in their `parentRefs` entry pointing to the traefik namespace.

### Ingress-nginx teardown sequencing (Requirement 6.1)

Ingress-nginx was already absent from both Terraform state and the cluster before the integration checks. The previous `null_resource` did not gate its destruction, used the default kubectl context, and ran on routine applies, so it was removed. There is no automatic Terraform teardown guard. Verify all five expected routes manually against the configured project kubeconfig, including both `Accepted=True` and `ResolvedRefs=True`, before further cleanup.

### cert-manager Certificate failure

If cert-manager fails to issue the wildcard certificate, the Gateway HTTPS listener will serve Traefik's self-signed default certificate rather than dropping connections (Traefik's default fallback behaviour satisfies Requirement 5.4). An alert can be added to the existing Grafana alerting stack using the `certmanager_certificate_expiration_timestamp_seconds` metric from the cert-manager Helm release (the cert-manager Grafana dashboard gnetId 20842 already visualises this).

### Grafana LogQL filter update

The existing Grafana alert rules in `modules/grafana/helm.tf` filter out the `ingress-nginx` namespace to avoid alert noise from the ingress controller:

```
namespace!~"grafana|logging|ingress-nginx"
```

After migration, replace `ingress-nginx` with `traefik`:

```
namespace!~"grafana|logging|traefik"
```

This change is in `modules/grafana/helm.tf` and applies to the `pod-error-logs` and `pod-fatal-logs` alert rule expressions.

---

## Testing Strategy

This feature is an IaC migration. All acceptance criteria fall into the SMOKE or INTEGRATION categories. Property-based testing is not applicable because:

- There are no pure functions with varying input/output to test.
- All correctness claims are either structural properties of the Terraform code (verifiable by code review or `terraform plan`) or runtime behaviors of external systems (Traefik, cert-manager, MetalLB, Cloudflare).

### Unit and smoke tests (Terraform)

The existing `iac/k8s/terraform/tests/` directory (`.tftest.hcl` files, as used in `iac/backups/terraform/tests/storage.tftest.hcl`) can be extended with:

| Test file | What it checks |
|---|---|
| `tests/traefik_module.tftest.hcl` | Gateway API CRD resources appear in plan output; `helm_release.traefik` exists; `kubectl_manifest.gateway` exists with correct listeners. |
| `tests/httproutes.tftest.hcl` | Each service module plan includes a `kubectl_manifest` with `kind=HTTPRoute`; no `ingress.enabled=true` Helm value remains. |

These tests use `terraform test` with mock providers and do not require a live cluster.

### Integration tests (manual / CI)

Run after `terraform apply` against the live cluster:

1. **External IP assigned:** `kubectl get svc -n traefik traefik -o jsonpath='{.status.loadBalancer.ingress[0].ip}'` → matches `var.lb_reserved_ip` (`192.168.1.251` in `env.tfvars`).
2. **GatewayClass accepted:** `kubectl get gatewayclass traefik -o jsonpath='{.status.conditions[?(@.type=="Accepted")].status}'` → `True`.
3. **Gateway listeners ready:** `kubectl get gateway -n traefik traefik-gateway` → both listeners `Programmed=True`.
4. **All HTTPRoutes accepted:** `kubectl get httproute -A` → all five routes `Accepted=True`, `ResolvedRefs=True`.
5. **TLS certificate issued:** `kubectl get certificate -n traefik iotropolis-wildcard` → `Ready=True`.
6. **HTTP redirect:** `curl -I http://hass.<root_domain>` → `301` with `Location: https://hass.<root_domain>`.
7. **HTTPS response:** `curl https://hass.<root_domain>` → `200` from Home Assistant.
8. **mTLS probe unchanged:** Prometheus target `blackbox-mtls-denial` → `Up=1`, no changes to scrape config.
9. **Post-teardown idempotency:** After removing `module.ingress-nginx`, run `terraform plan` → zero changes.

### Rollback plan

Because ingress-nginx and Traefik can coexist on the cluster simultaneously (they use different `IngressClass` / `GatewayClass` names), the migration can be performed incrementally:

1. Apply the `traefik` module while `ingress-nginx` is still running.
2. Update DNS or test via `/etc/hosts` to verify Traefik serves all five services.
3. Only after all integration tests pass, remove `module.ingress-nginx` from `main.tf` and run `terraform apply`.
4. If rollback is needed before step 3, re-enable the ingress blocks in service Helm values and re-apply.

---

## File Structure

```
iac/k8s/terraform/
├── main.tf                          # replace module "ingress-nginx" → module "traefik"
├── variables.tf                     # rename ingress_* → traefik_* vars
└── modules/
    ├── traefik/                     # NEW (replaces modules/ingress/)
    │   ├── namespace.tf
    │   ├── crds.tf                  # kubectl_manifest for Gateway API CRDs
    │   ├── helm.tf                  # Traefik v3 Helm release
    │   ├── gateway.tf               # kubectl_manifest for Gateway resource
    │   ├── certificate.tf           # kubectl_manifest for wildcard Certificate
    │   ├── variables.tf
    │   ├── outputs.tf               # gateway_name, gateway_namespace
    │   └── files/
    │       └── gateway-api-crds-v1.2.1.yaml  # pinned upstream CRD bundle
    ├── ingress/                     # RETAINED until teardown confirmed; then removed
    ├── homeassistant/
    │   ├── helm.tf                  # remove ingress: block
    │   └── httproute.tf             # NEW: kubectl_manifest HTTPRoute
    ├── nextcloud/
    │   ├── helm.tf                  # remove ingress: block
    │   └── httproute.tf             # NEW
    ├── zigbee2mqtt/
    │   ├── helm.tf                  # remove ingress: block
    │   └── httproute.tf             # NEW
    ├── grafana/
    │   ├── helm.tf                  # remove ingress: block; update LogQL filter
    │   └── httproute.tf             # NEW
    └── uptime-kuma/
        ├── helm.tf                  # remove ingress: block
        └── httproute.tf             # NEW
```

---

## Design Decisions

### Decision 1: Wildcard certificate vs. per-hostname certificates

**Options considered:**
- **A) Single wildcard `Certificate` for `*.<root_domain>`, managed in `modules/traefik/`.** One cert renewal event covers all five services. The Gateway HTTPS listener references one `Secret`. Simpler to manage; no changes needed in service modules when a new service is added.
- **B) Five per-hostname `Certificate` resources, one in each service module.** Each service module owns its own TLS secret and can rotate independently. Requires five cert-manager ACME challenges on initial issue.

**Chosen: A — single wildcard certificate.**

Rationale: The cluster already uses a single ClusterIssuer with Cloudflare DNS-01, which trivially supports wildcard validation. All five hostnames share the same parent domain. A wildcard cert reduces cert-manager ACME rate-limit exposure (Let's Encrypt limits certificates per registered domain per week) and simplifies the Gateway listener configuration to a single `certificateRefs` entry. The only trade-off — a compromised wildcard secret exposes all five services — is acceptable for a private home-lab cluster behind Cloudflare.

### Decision 2: HTTP→HTTPS redirect mechanism

**Options considered:**
- **A) Entrypoint-level redirect in Traefik Helm values** (`ports.web.redirections.entryPoint`). Applied globally before any routing occurs; zero per-route configuration.
- **B) Dedicated `HTTPRoute` on port 80 with a `RequestRedirect` filter in each service module.** Standard Gateway API approach; explicitly observable as Kubernetes resources.

**Chosen: A — entrypoint-level redirect.**

Rationale: This home-lab has no service that should remain on plain HTTP after migration. A single global redirect in the Helm values is simpler than five additional `HTTPRoute` manifests. It also avoids a known issue in Traefik v3 where Gateway API redirect HTTPRoutes on port 80 can interact unexpectedly with the auto-redirect feature if both are configured simultaneously.

### Decision 3: Gateway API CRD installation method

**Options considered:**
- **A) `kubectl_manifest` referencing the upstream release YAML via HTTP data source.** Always fetches the latest pinned version on apply; requires outbound internet.
- **B) CRD YAML committed to repository as a local file.** Fully reproducible; no network dependency at apply time. Matches the air-gapped or restricted-network operations model.

**Chosen: B — local file.**

The file `modules/traefik/files/gateway-api-crds-v1.2.1.yaml` is downloaded once and committed. When upgrading the CRD version, the file is updated and the version pinned in `helm.tf` is bumped together in the same commit, keeping Gateway API CRDs and Traefik in sync. This satisfies Requirement 1.3 (lifecycle exclusively through Terraform) and Requirement 1.2 (descriptive failure when file is absent).

### Decision 4: Nextcloud body-size handling

The nginx `proxy-body-size: 0` annotation removed all body size limits for Nextcloud uploads. Traefik v3 has **no request body size limit by default** — it streams the body directly to the backend without buffering. No additional configuration is required. The Buffering middleware (`maxRequestBodyBytes`) is only needed to *add* a limit, not to remove one. This was confirmed in the Traefik community forum.

### Decision 5: Cross-namespace HTTPRoute references

The Gateway API `ReferenceGrant` resource is required when an HTTPRoute in namespace A wants to reference a backend Service in namespace B. In this design, each `HTTPRoute` lives in the **same namespace as its backend Service** (e.g., the `hass` HTTPRoute is in the `hass` namespace and references the `hass` Service in the same namespace). Therefore, no `ReferenceGrant` resources are needed for backend references.

The cross-namespace reference that *does* exist is the HTTPRoute referencing the `Gateway` in the `traefik` namespace via `parentRefs`. This direction (route→gateway) is controlled by the Gateway's `allowedRoutes.namespaces.from = "All"` setting, not by `ReferenceGrant`. Setting this to `All` on the Gateway is sufficient and is the documented approach for Traefik.
