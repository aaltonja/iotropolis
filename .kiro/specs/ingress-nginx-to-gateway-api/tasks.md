# Implementation Plan: ingress-nginx to Kubernetes Gateway API (Traefik v3)

## Overview

Migrate the iotropolis home-lab cluster from ingress-nginx to Traefik v3 as a Kubernetes Gateway API controller. The migration is incremental: the Traefik module is deployed and all five services are switched to HTTPRoutes while ingress-nginx remains running. Only after every HTTPRoute reaches `Accepted=True` is ingress-nginx torn down. All changes are Terraform/HCL.

## Tasks

- [x] 1. Download and commit Gateway API CRD bundle
  - Download `https://github.com/kubernetes-sigs/gateway-api/releases/download/v1.2.1/standard-install.yaml` and save it as `iac/k8s/terraform/modules/traefik/files/gateway-api-crds-v1.2.1.yaml`
  - This file must exist on disk before any `kubectl_manifest` resource in the traefik module references it via `file()`
  - _Requirements: 1.1, 1.2, 1.3_

- [x] 2. Create the `modules/traefik/` module scaffold
  - [x] 2.1 Create `modules/traefik/namespace.tf`
    - Define a `kubernetes_namespace_v1` resource for the `traefik` namespace
    - _Requirements: 2.1_

  - [x] 2.2 Create `modules/traefik/crds.tf`
    - Add a `kubectl_manifest` resource that loads the CRD bundle via `file("${path.module}/files/gateway-api-crds-v1.2.1.yaml")`
    - Add `lifecycle { prevent_destroy = true }` to avoid accidental CRD deletion
    - _Requirements: 1.1, 1.2, 1.3_

  - [x] 2.3 Create `modules/traefik/helm.tf`
    - Define a `helm_release` resource for `traefik` chart version `34.4.1`, image tag `v3.4.1`
    - Set `providers.kubernetesIngress.enabled = false` and `providers.kubernetesGateway.enabled = true`
    - Set `gateway.create = true` and `gateway.namespacePolicy = "All"` so the chart auto-creates the `traefik` GatewayClass
    - Configure entrypoints: `ports.web` on internal port 8000 / external 80 with HTTP→HTTPS redirect; `ports.websecure` on internal 8443 / external 443
    - Set `service.type = "LoadBalancer"` with `externalTrafficPolicy = "Local"`
    - Add `depends_on = [kubectl_manifest.gateway_api_crds, kubernetes_namespace_v1.traefik]`
    - _Requirements: 2.1, 2.2, 2.4, 3.4, 4.2_

  - [x] 2.4 Create `modules/traefik/gateway.tf`
    - Define a `kubectl_manifest` resource for the `Gateway` named `traefik-gateway` in the traefik namespace
    - Add an HTTP listener on port 8000 and an HTTPS listener on port 8443 with `allowedRoutes.namespaces.from = "All"` on both
    - Reference `iotropolis-wildcard-tls` secret for the HTTPS listener's `certificateRefs`
    - Add `depends_on = [kubectl_manifest.gateway_api_crds, helm_release.traefik]`
    - _Requirements: 3.1, 3.2, 3.3, 3.6_

  - [x] 2.5 Create `modules/traefik/certificate.tf`
    - Define a `kubectl_manifest` resource for a cert-manager `Certificate` named `iotropolis-wildcard` in the traefik namespace
    - Set `spec.secretName = "iotropolis-wildcard-tls"`, `spec.dnsNames = ["*.<root_domain>"]`, and `spec.issuerRef` pointing to `var.cluster_issuer`
    - Add `depends_on = [helm_release.traefik]`
    - _Requirements: 5.1, 5.2, 5.3_

  - [x] 2.6 Evaluate ingress-nginx teardown guard
    - The former `null_resource` ran on routine applies, used the default kubectl context, and did not gate ingress-nginx destruction. It was removed after confirming ingress-nginx is already absent.
    - Check all five expected routes manually for both `Accepted=True` and `ResolvedRefs=True` using the project kubeconfig.
    - _Requirements: 6.1_

  - [x] 2.7 Create `modules/traefik/variables.tf`
    - Declare input variables: `namespace` (default `"traefik"`), `release_name` (default `"traefik"`), `cluster_issuer`, `root_domain`, `chart_version` (default `"34.4.1"`), `image_tag` (default `"v3.4.1"`)
    - _Requirements: 2.1, 2.4_

  - [x] 2.8 Create `modules/traefik/outputs.tf`
    - Export `gateway_name = "traefik-gateway"` and `gateway_namespace = var.namespace`
    - These outputs are consumed by all five service modules for `parentRefs`
    - _Requirements: 4.1_

- [x] 3. Wire `module "traefik"` into root configuration
  - [x] 3.1 Add `module "traefik"` block to `iac/k8s/terraform/main.tf`
    - Replace the `module "ingress-nginx"` block with a commented-out copy (do not delete it yet — ingress-nginx stays running during migration)
    - Add `module "traefik"` with inputs: `namespace`, `release_name`, `cluster_issuer`, `root_domain`, and `depends_on = [module.cert-manager, module.load-balancer]`
    - _Requirements: 2.5, 7.1_

  - [x] 3.2 Update `iac/k8s/terraform/variables.tf`
    - Add `traefik_namespace` (default `"traefik"`) and `traefik_release_name` (default `"traefik"`) variables
    - Keep the existing `ingress_namespace` and `ingress_release_name` variables in place until teardown
    - _Requirements: 7.1, 7.2_

- [x] 4. Checkpoint — apply Traefik module only
  - Run `terraform apply -target=module.traefik` and verify: external IP matches `var.lb_reserved_ip` (currently `192.168.1.251`), GatewayClass `traefik` exists and is `Accepted=True`, Gateway listeners are `Programmed=True`, wildcard Certificate is `Ready=True`
  - Ensure all tests pass, ask the user if questions arise.

- [x] 5. Add HTTPRoute to `modules/homeassistant/`
  - [x] 5.1 Create `modules/homeassistant/httproute.tf`
    - Add a `kubectl_manifest` for an `HTTPRoute` named `hass` in the `hass` namespace
    - Set `parentRefs` to reference the `traefik-gateway` Gateway in the `traefik` namespace, `sectionName = "websecure"`
    - Set `hostnames = ["hass.<root_domain>"]` and route `PathPrefix /` to service `hass` on port 8080
    - Add `depends_on = [helm_release.hass]`
    - _Requirements: 4.1, 4.4_

  - [x] 5.2 Update `modules/homeassistant/helm.tf`
    - Set `ingress.enabled = false` in the Helm values (disable the nginx ingress block; keep it as `enabled = false` rather than deleting it so rollback is trivial)
    - Remove `cert-manager.io/cluster-issuer` annotation and `tls` block from ingress values
    - _Requirements: 6.3_

  - [x] 5.3 Update `modules/homeassistant/variables.tf`
    - Add `gateway_name` and `gateway_namespace` input variables
    - Remove `cluster_issuer` variable (TLS is now handled by the shared wildcard)
    - _Requirements: 4.1_

  - [x] 5.4 Update the `module "homeassistant"` block in `main.tf`
    - Pass `gateway_name = module.traefik.gateway_name` and `gateway_namespace = module.traefik.gateway_namespace`
    - Replace `depends_on = [module.mqtt, module.ingress-nginx]` with `depends_on = [module.mqtt, module.traefik]`
    - Remove `cluster_issuer` argument
    - _Requirements: 4.1, 7.1_

- [x] 6. Add HTTPRoute to `modules/nextcloud/`
  - [x] 6.1 Create `modules/nextcloud/httproute.tf`
    - Add a `kubectl_manifest` for an `HTTPRoute` named `nextcloud` in the `nextcloud` namespace
    - Set `parentRefs` to `traefik-gateway` / `traefik` namespace, `sectionName = "websecure"`
    - Set `hostnames = ["nextcloud.<root_domain>"]` and route `PathPrefix /` to service `nextcloud` on port 8080
    - No body-size configuration is needed — Traefik v3 has no request body limit by default, satisfying the `proxy-body-size: 0` requirement
    - Add `depends_on = [helm_release.nextcloud]`
    - _Requirements: 4.1, 4.3, 4.4_

  - [x] 6.2 Update `modules/nextcloud/helm.tf`
    - Set `ingress.enabled = false` in the Helm values
    - Remove `cert-manager.io/cluster-issuer` annotation and `tls` block
    - _Requirements: 6.3_

  - [x] 6.3 Update `modules/nextcloud/variables.tf`
    - Add `gateway_name` and `gateway_namespace` input variables
    - Remove `cluster_issuer` variable
    - _Requirements: 4.1_

  - [x] 6.4 Update the `module "nextcloud"` block in `main.tf`
    - Pass `gateway_name` and `gateway_namespace` from `module.traefik` outputs
    - Replace `depends_on = [module.ingress-nginx, module.cert-manager]` with `depends_on = [module.traefik, module.cert-manager]`
    - Remove `cluster_issuer` argument
    - _Requirements: 4.1, 7.1_

- [x] 7. Add HTTPRoute to `modules/zigbee2mqtt/`
  - [x] 7.1 Create `modules/zigbee2mqtt/httproute.tf`
    - Add a `kubectl_manifest` for an `HTTPRoute` named `z2m` in the `zigbee2mqtt` namespace
    - Set `parentRefs` to `traefik-gateway` / `traefik` namespace, `sectionName = "websecure"`
    - Set `hostnames = ["z2m.<root_domain>"]` and route `PathPrefix /` to service `zigbee2mqtt` on port 8080
    - Add `depends_on = [helm_release.zigbee2mqtt]`
    - _Requirements: 4.1, 4.4_

  - [x] 7.2 Update `modules/zigbee2mqtt/helm.tf`
    - Set `ingress.enabled = false` in the Helm values
    - Remove `cert-manager.io/cluster-issuer` annotation and `tls` block
    - _Requirements: 6.3_

  - [x] 7.3 Update `modules/zigbee2mqtt/variables.tf`
    - Add `gateway_name` and `gateway_namespace` input variables
    - Remove `cluster_issuer` variable
    - _Requirements: 4.1_

  - [x] 7.4 Update the `module "zigbee2mqtt"` block in `main.tf`
    - Pass `gateway_name` and `gateway_namespace` from `module.traefik` outputs
    - Replace `depends_on` reference to `module.ingress-nginx` with `module.traefik`
    - Remove `cluster_issuer` argument
    - _Requirements: 4.1, 7.1_

- [x] 8. Add HTTPRoute to `modules/grafana/`
  - [x] 8.1 Create `modules/grafana/httproute.tf`
    - Add a `kubectl_manifest` for an `HTTPRoute` named `grafana` in the `grafana` namespace
    - Set `parentRefs` to `traefik-gateway` / `traefik` namespace, `sectionName = "websecure"`
    - Set `hostnames = ["monitoring.<root_domain>"]` and route `PathPrefix /` to service `grafana` on port 80
    - Add `depends_on = [helm_release.grafana]`
    - _Requirements: 4.1, 4.4, 8.1_

  - [x] 8.2 Update `modules/grafana/helm.tf`
    - Set `ingress.enabled = false` in the Helm values
    - Remove `cert-manager.io/cluster-issuer` annotation and `tls` block from the ingress section
    - Update both Loki LogQL expressions in the alert rules: replace `namespace!~"grafana|logging|ingress-nginx"` with `namespace!~"grafana|logging|traefik"` (affects `pod-error-logs` and `pod-fatal-logs` rule expressions)
    - Verified both deployed Grafana alert rules exclude the Traefik namespace.
    - _Requirements: 6.3_

  - [x] 8.3 Update `modules/grafana/variables.tf`
    - Add `gateway_name` and `gateway_namespace` input variables
    - Remove `cluster_issuer` variable
    - _Requirements: 4.1_

  - [x] 8.4 Update the `module "grafana"` block in `main.tf`
    - Pass `gateway_name` and `gateway_namespace` from `module.traefik` outputs
    - Replace `depends_on` reference to `module.ingress-nginx` with `module.traefik`
    - Remove `cluster_issuer` argument
    - _Requirements: 4.1, 7.1_

- [x] 9. Add HTTPRoute to `modules/uptime-kuma/`
  - [x] 9.1 Create `modules/uptime-kuma/httproute.tf`
    - Add a `kubectl_manifest` for an `HTTPRoute` named `uptime-kuma` in the `uptime-kuma` namespace
    - Set `parentRefs` to `traefik-gateway` / `traefik` namespace, `sectionName = "websecure"`
    - Set `hostnames = ["status.<root_domain>"]` and route `PathPrefix /` to service `uptime-kuma` on port 3001
    - Add `depends_on = [helm_release.uptime_kuma]`
    - _Requirements: 4.1, 4.4_

  - [x] 9.2 Update `modules/uptime-kuma/helm.tf`
    - Set `ingress.enabled = false` in the Helm values
    - Remove `cert-manager.io/cluster-issuer` annotation and `tls` block
    - _Requirements: 6.3_

  - [x] 9.3 Update `modules/uptime-kuma/variables.tf`
    - Add `gateway_name` and `gateway_namespace` input variables
    - Remove `cluster_issuer` variable
    - _Requirements: 4.1_

  - [x] 9.4 Update the `module "uptime-kuma"` block in `main.tf` (if it exists) or add it
    - Pass `gateway_name` and `gateway_namespace` from `module.traefik` outputs
    - Replace any `depends_on` reference to `module.ingress-nginx` with `module.traefik`
    - Remove `cluster_issuer` argument
    - _Requirements: 4.1, 7.1_

- [x] 10. Checkpoint — apply full service migration
  - Run `terraform apply` to deploy all five HTTPRoute resources and disable all five nginx ingress blocks
  - Verify via `terraform plan` that the plan shows zero unexpected changes after apply
  - Ensure all tests pass, ask the user if questions arise.

- [x] 11. Write Terraform unit tests
  - [x] 11.1 Create `iac/k8s/terraform/tests/traefik_module.tftest.hcl`
    - Use mock providers to verify the plan includes `helm_release.traefik`, `kubectl_manifest.gateway_api_crds`, and `kubectl_manifest.gateway` with both listeners (port 8000 HTTP and 8443 HTTPS)
    - _Requirements: 2.1, 2.2, 3.1_

  - [x] 11.2 Create `iac/k8s/terraform/tests/httproutes.tftest.hcl`
    - Verify that each of the five service modules includes a `kubectl_manifest` resource with `kind = "HTTPRoute"` in the plan output
    - Verify that no service module Helm values contain `ingress.enabled = true`
    - _Requirements: 4.1, 6.3, 7.2_

- [x] 12. Integration tests against live cluster
  - [x] 12.1 Verify external IP assignment and GatewayClass acceptance
    - Run: `kubectl get svc -n traefik traefik -o jsonpath='{.status.loadBalancer.ingress[0].ip}'` → must match `var.lb_reserved_ip` (currently `192.168.1.251`)
    - Run: `kubectl get gatewayclass traefik -o jsonpath='{.status.conditions[?(@.type=="Accepted")].status}'` → must return `True`
    - _Requirements: 2.2, 3.4_

  - [x] 12.2 Verify Gateway listeners and all five HTTPRoutes
    - Run: `kubectl get gateway -n traefik traefik-gateway` → both listeners `Programmed=True`
    - Run: `kubectl get httproute -A` → all five routes show `Accepted=True` and `ResolvedRefs=True`
    - _Requirements: 3.1, 4.1, 6.1_

  - [x] 12.3 Verify TLS certificate and HTTP→HTTPS redirect
    - Run: `kubectl get certificate -n traefik iotropolis-wildcard` → `Ready=True`
    - Run: `curl -I http://hass.<root_domain>` → response is `301` with `Location: https://hass.<root_domain>`
    - Run: `curl https://hass.<root_domain>` → `200` from Home Assistant
    - Origin verification via Traefik port-forward passed (301 redirect and HTTPS 200 with certificate verification). Public HTTP and HTTPS requests from the operator machine received Cloudflare 403. The owner waived the public checks due to Cloudflare IP restrictions; the in-cluster HTTPS probe reports 200.
    - _Requirements: 3.3, 4.2, 5.2_

  - [x] 12.4 Verify mTLS probes are unaffected
    - Confirm Prometheus target `blackbox-mtls-denial` shows `Up=1` for both `monitoring.<root_domain>` and `z2m.<root_domain>`
    - Confirm Grafana alert `infra-mtls-protection` is in `Normal` state
    - _Requirements: 8.1, 8.2, 8.4_

- [x] 13. Checkpoint — integration tests passed, proceed to teardown
  - Verify all five HTTPRoutes manually with the project kubeconfig: each must show `Accepted=True` and `ResolvedRefs=True`. Ingress-nginx was already absent from the cluster and Terraform state when this was checked; no Terraform teardown guard is in effect.
  - Ensure all tests pass, ask the user if questions arise.

- [x] 14. Remove ingress-nginx
  - [x] 14.1 Remove the `module "ingress-nginx"` block from `main.tf`
    - Delete the entire `module "ingress-nginx"` block
    - Remove `var.ingress_namespace` and `var.ingress_release_name` references
    - The Helm release and namespace were already absent from Terraform state and the cluster; no teardown apply was needed.
    - _Requirements: 6.1, 6.2, 6.4_

  - [x] 14.2 Remove ingress-nginx variable declarations from `variables.tf`
    - Delete `ingress_namespace` and `ingress_release_name` variable blocks
    - _Requirements: 7.1, 7.2_

  - [x] 14.3 Delete `modules/ingress/` directory
    - Remove the ingress module files and directory.
    - _Requirements: 6.2_

- [x] 15. Final validation — Terraform state idempotency
  - Run `terraform plan` after all teardown steps complete
  - The plan must show zero resource changes
  - Confirm no `Ingress`-kind objects remain in the cluster: `kubectl get ingress -A` must return an empty list
  - _Requirements: 6.3, 7.2, 7.4_

## Notes

- Tasks marked with `*` are optional and can be skipped for a faster migration (integration tests are strongly recommended before teardown, however)
- Ingress-nginx was already absent before task 13; do not assume coexistence or an automatic teardown guard. Verify all five HTTPRoutes manually before further cleanup.
- TLS is owned centrally by the shared wildcard Certificate in `modules/traefik/`. Ingress-nginx has already been removed, so reverting to it would require a separately planned deployment and rollback.
- The Grafana LogQL filter change in task 8.2 is required so the `pod-error-logs` and `pod-fatal-logs` alert rules do not generate noise from Traefik's own logs

## Task Dependency Graph

```json
{
  "waves": [
    { "id": 0, "tasks": ["1"] },
    { "id": 1, "tasks": ["2.1", "2.7"] },
    { "id": 2, "tasks": ["2.2", "2.3"] },
    { "id": 3, "tasks": ["2.4", "2.5", "2.6", "2.8"] },
    { "id": 4, "tasks": ["3.1", "3.2"] },
    { "id": 5, "tasks": ["4"] },
    { "id": 6, "tasks": ["5.1", "5.2", "5.3", "6.1", "6.2", "6.3", "7.1", "7.2", "7.3", "8.1", "8.2", "8.3", "9.1", "9.2", "9.3"] },
    { "id": 7, "tasks": ["5.4", "6.4", "7.4", "8.4", "9.4"] },
    { "id": 8, "tasks": ["10"] },
    { "id": 9, "tasks": ["11.1", "11.2", "12.1", "12.2", "12.3", "12.4"] },
    { "id": 10, "tasks": ["13"] },
    { "id": 11, "tasks": ["14.1"] },
    { "id": 12, "tasks": ["14.2", "14.3"] },
    { "id": 13, "tasks": ["15"] }
  ]
}
```
