resource "kubernetes_manifest" "mosquitto_service" {
  manifest = yamldecode(templatefile("${path.module}/service.yaml", {
    release_name   = var.release_name
    namespace      = kubernetes_namespace.mosquitto.metadata[0].name
    mqtt_port      = var.mqtt_port
    websocket_port = var.websocket_port
  }))
}
