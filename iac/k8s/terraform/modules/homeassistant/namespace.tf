moved {
  from = kubernetes_namespace.hass
  to   = kubernetes_namespace_v1.hass
}

resource "kubernetes_namespace_v1" "hass" {
  metadata {
    name = var.namespace
  }
}