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
          port     = 8000
          protocol = "HTTP"
          allowedRoutes = {
            namespaces = { from = "All" }
          }
        },
        {
          name     = "websecure"
          port     = 8443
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
