resource "kubectl_manifest" "gateway_api_crds" {
  yaml_body = file("${path.module}/files/gateway-api-crds-v1.2.1.yaml")

  lifecycle {
    prevent_destroy = true
  }
}
