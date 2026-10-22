moved {
  from = kubernetes_namespace.zigbee2mqtt
  to   = kubernetes_namespace_v1.zigbee2mqtt
}

resource "kubernetes_namespace_v1" "zigbee2mqtt" {
  metadata {
    name = var.namespace
  }
}