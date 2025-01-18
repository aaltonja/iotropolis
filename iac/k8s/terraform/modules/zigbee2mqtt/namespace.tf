resource "kubernetes_namespace" "zigbee2mqtt" {
  metadata {
    name = var.namespace
  }
}