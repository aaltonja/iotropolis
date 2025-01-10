resource "kubernetes_namespace" "zigbee2mqtt" {
  metadata {
    name = "zigbee2mqtt"
  }
}