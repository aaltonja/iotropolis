# From version 0.13 onwards, cannot use configInline 
# Instead use custom resources https://tech.aufomm.com/convert-metallb-configinline-to-crs-for-layer-2-protocol/

resource "helm_release" "metallb" {
  name       = var.release_name
  namespace  = var.namespace
  chart      = "metallb"
  repository = "https://metallb.github.io/metallb"
  version    = "0.15.3"

  values = [
    yamlencode({
      controller = {
        tolerations = []
      }
      speaker = {
        tolerations = []
      }
    })
  ]
}
