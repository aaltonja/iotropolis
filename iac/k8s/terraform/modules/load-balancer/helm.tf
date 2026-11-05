# From version 0.13 onwards, cannot use configInline 
# Instead use custom resources https://tech.aufomm.com/convert-metallb-configinline-to-crs-for-layer-2-protocol/

resource "helm_release" "metallb" {
  name       = var.release_name
  namespace  = var.namespace
  chart      = "metallb"
  repository = "https://metallb.github.io/metallb"
  version    = "0.16.2"

  values = [
    yamlencode({
      # This cluster uses L2Advertisement only; FRR-K8s is a BGP backend.
      frrk8s = {
        enabled = false
      }
      controller = {
        tolerations = []
      }
      speaker = {
        tolerations = []
      }
    })
  ]
}
