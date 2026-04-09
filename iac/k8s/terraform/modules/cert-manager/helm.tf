resource "helm_release" "cert_manager" {
  name       = var.release_name
  chart      = "cert-manager"
  repository = "https://charts.jetstack.io"
  version    = "v1.20.1"
  namespace  = var.namespace

  values = [
    yamlencode({
      crds = {
        enabled = true
      }
    })
  ]
}
