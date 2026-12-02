resource "kubectl_manifest" "httproute" {
  yaml_body = yamlencode({
    apiVersion = "gateway.networking.k8s.io/v1"
    kind       = "HTTPRoute"
    metadata = {
      name      = "nextcloud"
      namespace = var.namespace
    }
    spec = {
      parentRefs = [
        {
          name        = var.gateway_name
          namespace   = var.gateway_namespace
          sectionName = "websecure"
        }
      ]
      hostnames = ["nextcloud.${var.root_domain}"]
      rules = [
        {
          matches = [{ path = { type = "PathPrefix", value = "/" } }]
          backendRefs = [
            {
              name = var.release_name
              port = 8080
            }
          ]
        }
      ]
    }
  })
  depends_on = [helm_release.nextcloud]
}
