# Define the IP Address Pool
resource "kubectl_manifest" "metallb_ip_pool" {
  depends_on = [helm_release.metallb]

  yaml_body = yamlencode({
    apiVersion = "metallb.io/v1beta1"
    kind       = "IPAddressPool"
    metadata = {
      name      = "default-pool"
      namespace = "${var.namespace}"
    }
    spec = {
      addresses = [
        "${var.reserved_ip}/32" # Use your reserved IP range here
      ]
    }
  })
}

# Define the L2 Advertisement
resource "kubectl_manifest" "metallb_l2_advertisement" {
  depends_on = [helm_release.metallb]

  yaml_body = yamlencode({
    apiVersion = "metallb.io/v1beta1"
    kind       = "L2Advertisement"
    metadata = {
      name      = "l2-ip"
      namespace = "${var.namespace}"
    }
    spec = {
      ipAddressPools = [
        "default-pool" # Reference the pool defined above
      ]
    }
  })
}