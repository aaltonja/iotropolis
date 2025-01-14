resource "kubernetes_manifest" "mosquitto_deployment" {
  manifest = yamldecode(templatefile("${path.module}/deployment.yaml", {
    release_name   = var.release_name
    namespace      = kubernetes_namespace.mosquitto.metadata[0].name
    replicas       = var.replicas
    image          = var.image_tag
    mqtt_port      = var.mqtt_port
    websocket_port = var.websocket_port
  }))
}
