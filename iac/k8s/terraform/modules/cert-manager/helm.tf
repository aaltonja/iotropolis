resource "helm_release" "cert_manager" {
  name       = var.release_name
  chart      = "cert-manager"
  repository = "https://charts.jetstack.io"
  version    = "v1.21.3"
  namespace  = var.namespace

  values = [
    yamlencode({
      crds = {
        enabled = true
      }
    })
  ]
}
