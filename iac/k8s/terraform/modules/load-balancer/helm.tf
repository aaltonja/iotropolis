resource "helm_release" "metallb" {
  name       = var.release_name
  namespace  = var.namespace
  chart      = "metallb"
  repository = "https://metallb.github.io/metallb"
  version    = "0.14.8"

  values = [
    yamlencode({
      controller = {
        tolerations = []
      }
      speaker = {
        tolerations = []
      }
      #configInline = {
      #  address-pools = [
      #    {
      #      name = "default"
      #      protocol = "layer2"
      #      addresses = [
      #        "${var.reserved_ip}/32" # Replace with your reserved IP address or range
      #      ]
      #    }
      #  ]
      #}
    })
  ]
}