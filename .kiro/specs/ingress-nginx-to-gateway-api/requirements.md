# Requirements Document

## Introduction

Replace the ingress-nginx Helm release with a modern Kubernetes Gateway API implementation in the iotropolis home-lab cluster. The cluster runs on MicroK8s (ARM64, single node) and is managed entirely via Terraform modules with Helm releases. All five HTTP services — Home Assistant, Nextcloud, Zigbee2MQTT, Grafana, and Uptime Kuma — currently use `ingressClassName: nginx` or nginx-specific annotations for TLS termination and HTTPS redirect. The migration replaces these with Gateway API resources (`GatewayClass`, `Gateway`, `HTTPRoute`) managed as Terraform code, while keeping MetalLB, cert-manager, and Cloudflare DNS-01 TLS unchanged.

The chosen replacement is **Traefik v3** acting as a pure reverse proxy and Gateway API implementation, deployed via Helm. Traefik v3 has stable upstream support for Gateway API v1 (`GatewayClass`, `Gateway`, `HTTPRoute`) and operates entirely at the proxy layer without touching the CNI layer. MicroK8s continues to use its built-in default CNI (Calico-based) unchanged.

## Glossary

- **Gateway_Controller**: The Helm-deployed workload (e.g. Traefik v3) that watches `GatewayClass` and `Gateway` resources and programs the data plane.
- **GatewayClass**: A cluster-scoped Kubernetes resource that names the controller responsible for a class of Gateways.
- **Gateway**: A namespaced Kubernetes resource that requests a listener (port, protocol, TLS) from the Gateway_Controller.
- **HTTPRoute**: A namespaced Kubernetes resource that attaches to a Gateway and routes HTTP/HTTPS traffic to a Kubernetes Service.
- **TLS_Secret**: A Kubernetes Secret of type `kubernetes.io/tls` that holds a certificate and private key, populated by cert-manager.
- **Cluster_Issuer**: The cert-manager `ClusterIssuer` resource that provisions TLS certificates via Cloudflare DNS-01.
- **MetalLB**: The existing load-balancer controller that assigns the reserved external IP to the Gateway's Service.
- **Terraform_Module**: A directory under `iac/k8s/terraform/modules/` containing `.tf` files managed by Terraform and applied via the existing CI pipeline.
- **Service_Module**: Any Terraform module that currently declares an `ingress:` block referencing `ingressClassName: nginx` — specifically the modules for Home Assistant, Nextcloud, Zigbee2MQTT, Grafana, and Uptime Kuma.

## Requirements

### Requirement 1: Deploy Gateway API CRDs

**User Story:** As a cluster operator, I want the Gateway API CRDs installed before any other Gateway API resources are created, so that Kubernetes can validate Gateway, GatewayClass, and HTTPRoute manifests at apply time.

#### Acceptance Criteria

1. THE Terraform_Module for the Gateway_Controller SHALL install the standard Gateway API CRD bundle (v1 channel) as a prerequisite before the Gateway_Controller Helm release is applied.
2. WHEN the Gateway API CRDs are absent from the cluster, THE Terraform_Module SHALL fail with a descriptive error rather than silently skipping CRD installation.
3. THE Terraform_Module SHALL manage CRD lifecycle (create, update, delete) exclusively through Terraform so that no manual `kubectl apply` step is required.

### Requirement 2: Deploy the Gateway Controller

**User Story:** As a cluster operator, I want a Gateway API–capable controller running in the cluster, so that `Gateway` and `HTTPRoute` resources are reconciled into live load-balancing rules.

#### Acceptance Criteria

1. THE Terraform_Module SHALL deploy Traefik v3 as a Helm release in a dedicated namespace.
2. THE Traefik v3 Helm release SHALL create a `GatewayClass` resource named `traefik` that Service_Modules can reference by name.
3. WHEN the Gateway_Controller pod restarts, THE Gateway_Controller SHALL restore all active `HTTPRoute` rules without manual intervention.
4. THE Gateway_Controller Helm release SHALL pin both the chart version and the Traefik container image tag in Terraform source so that `terraform apply` is reproducible across runs.
5. THE Terraform_Module SHALL declare `depends_on` relationships so that cert-manager and MetalLB are ready before the Gateway_Controller is applied.

### Requirement 3: Create the Shared Gateway

**User Story:** As a cluster operator, I want a single Gateway resource that listens on ports 80 and 443, so that all five services share one external IP and one TLS termination point.

#### Acceptance Criteria

1. THE Terraform_Module SHALL create a `Gateway` resource with an HTTP listener on port 80 and an HTTPS listener on port 443.
2. THE Gateway SHALL reference the `GatewayClass` created by the Gateway_Controller.
3. THE Gateway HTTPS listener SHALL terminate TLS using a TLS_Secret provisioned by cert-manager via the Cluster_Issuer.
4. THE MetalLB SHALL assign the reserved external IP configured by `var.lb_reserved_ip` (`192.168.1.251` in `env.tfvars`) to the Gateway's LoadBalancer Service.
5. WHEN a TLS_Secret referenced by the Gateway is renewed by cert-manager, THE Gateway_Controller SHALL reload the new certificate without restarting the Gateway pod.
6. THE Gateway SHALL be created in a dedicated namespace separate from the Service_Modules' namespaces.

### Requirement 4: Create HTTPRoutes for All Services

**User Story:** As a cluster operator, I want each service to declare its own HTTPRoute resource, so that routing rules are co-located with the service's Terraform module and independently maintainable.

#### Acceptance Criteria

1. THE Terraform_Module for each Service_Module SHALL create an `HTTPRoute` resource that attaches to the shared Gateway and routes traffic to the service's ClusterIP Service.
2. WHEN an HTTP request arrives on port 80, THE Gateway_Controller SHALL redirect it to HTTPS on port 443 for all five services.
3. THE HTTPRoute for Nextcloud SHALL preserve the `proxy-body-size: 0` (unlimited) behaviour currently set via `nginx.ingress.kubernetes.io/proxy-body-size`.
4. THE HTTPRoute resources SHALL route the following hostnames: `hass.<root_domain>`, `nextcloud.<root_domain>`, `z2m.<root_domain>`, `monitoring.<root_domain>`, `status.<root_domain>`.
5. WHEN two HTTPRoute resources claim the same hostname, THE Gateway_Controller SHALL apply the standard Gateway API conflict resolution rule (oldest HTTPRoute wins) and emit a conflict status condition on the losing HTTPRoute so that the conflict is observable via `kubectl get httproute`.

### Requirement 5: Migrate cert-manager TLS Integration

**User Story:** As a cluster operator, I want cert-manager to continue provisioning TLS certificates for all five hostnames, so that Let's Encrypt certificates are renewed automatically without changing the DNS-01 challenge workflow.

#### Acceptance Criteria

1. THE cert-manager Cluster_Issuer SHALL remain unchanged (Cloudflare DNS-01, same ACME email and API token).
2. WHEN the Gateway API route is configured, THE cert-manager SHALL provision a TLS_Secret for each hostname by creating an explicit `Certificate` resource that references the Cluster_Issuer, without relying on gateway-shim annotations.
3. THE existing TLS_Secrets created for ingress-nginx SHALL be migrated or replaced by cert-manager so that no manual secret copy step is required.
4. IF cert-manager fails to renew a TLS_Secret before it expires, THEN THE Gateway_Controller SHALL continue serving the expired certificate rather than dropping HTTPS traffic.

### Requirement 6: Remove ingress-nginx

**User Story:** As a cluster operator, I want ingress-nginx removed from the cluster after the migration, so that no redundant controller consumes cluster resources or holds the external IP.

#### Acceptance Criteria

1. WHEN all HTTPRoute resources have a status condition of `Accepted=True` from the Gateway_Controller, THE operator SHALL be permitted to destroy the ingress-nginx Helm release via `terraform destroy -target` without affecting live traffic on the Gateway. WHILE any HTTPRoute has not yet reached `Accepted=True`, THE Terraform_Module SHALL block ingress-nginx removal.
2. THE Terraform_Module for ingress-nginx SHALL be removable from `main.tf` without leaving orphaned Kubernetes resources (Namespace, Deployment, Service, IngressClass).
3. AFTER ingress-nginx is removed, THE existing `Ingress` resource blocks in Service_Module Helm values SHALL be replaced with HTTPRoute Terraform resources so that no `Ingress`-kind objects remain in the cluster.
4. THE MetalLB `IPAddressPool` and `L2Advertisement` custom resources SHALL remain in place and be re-associated with the Gateway's Service after ingress-nginx is removed.

### Requirement 7: Terraform State Consistency

**User Story:** As a cluster operator, I want the Terraform state to accurately reflect all Gateway API resources, so that future `terraform plan` runs show no unexpected diffs.

#### Acceptance Criteria

1. THE `GatewayClass`, `Gateway`, and `HTTPRoute` resources SHALL be managed as `kubectl_manifest` or native Kubernetes Terraform resources so that they appear in Terraform state.
2. WHEN `terraform plan` is run after a successful migration, THE plan SHALL show zero resource changes for Gateway API resources.
3. THE Terraform_Module SHALL not use `local-exec` provisioners to apply Gateway API manifests outside Terraform state tracking.
4. IF a Gateway API resource is deleted outside Terraform (e.g. via `kubectl delete`), THEN THE next `terraform apply` SHALL recreate it without operator intervention.

### Requirement 8: Preserve mTLS Monitoring

**User Story:** As a cluster operator, I want the mTLS denial probes for Grafana and Zigbee2MQTT to continue working after the migration, so that the Grafana alert `infra-mtls-protection` keeps detecting Cloudflare enforcement gaps — mTLS is enforced entirely by Cloudflare at the edge, and the probe endpoints must remain reachable through the new Gateway so Cloudflare can continue doing its job.

#### Acceptance Criteria

1. THE `blackbox-mtls-denial` probe job SHALL continue targeting `https://monitoring.<root_domain>` and `https://z2m.<root_domain>` after ingress-nginx is removed.
2. AFTER ingress-nginx is removed, THE Prometheus scrape configuration for the `blackbox-mtls-denial` job SHALL require no changes to scrape targets or probe modules.
3. AFTER ingress-nginx is removed, WHEN a request without a valid client certificate arrives at a Cloudflare-protected hostname, THE Cloudflare edge SHALL return HTTP 403 — this behaviour is external to the cluster and is verified by the `blackbox-mtls-denial` probe, not enforced by the Gateway_Controller.
4. THE Grafana alert rule `infra-mtls-protection` (uid `infra-mtls-protection`) SHALL fire within its configured 2-minute `for` window if mTLS enforcement is absent after the migration.
