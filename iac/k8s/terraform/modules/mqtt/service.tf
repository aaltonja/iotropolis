resource "kubernetes_service_v1" "mosquitto" {
  metadata {
    name      = var.release_name
    namespace = var.namespace
  }

  spec {
    type = "ClusterIP"

    selector = {
      app = var.release_name
    }

    port {
      protocol    = "TCP"
      port        = var.mqtt_port
      target_port = var.mqtt_port
    }

    port {
      protocol    = "TCP"
      port        = var.websocket_port
      target_port = var.websocket_port
    }
  }
}
