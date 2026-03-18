resource "helm_release" "ingress_nginx" {
  name       = var.release_name
  namespace  = var.namespace
  chart      = "ingress-nginx"
  repository = "https://kubernetes.github.io/ingress-nginx"
  version    = "4.15.0"


  values = [
    yamlencode({
      controller = {
        service = {
          type                  = "LoadBalancer"
          externalTrafficPolicy = "Local"
        }
        ingressClassResource = {
          name    = "nginx"
          enabled = true
          default = true
        }
        admissionWebhooks = {
          enabled = true
          certManager = {
            enabled = true
          }
        }
      }
    })
  ]
}