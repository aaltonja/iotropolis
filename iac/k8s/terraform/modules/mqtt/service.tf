resource "kubernetes_service_v1" "mosquitto" {
  metadata {
    name      = var.release_name
    namespace = var.namespace
    annotations = {
      # TODO Add any necessary annotations here
    }
  }

  spec {
    type = "ClusterIP"

    selector = {
      app = var.release_name
    }

    port {
      name        = "mqtt"
      protocol    = "TCP"
      port        = var.mqtt_port
      target_port = var.mqtt_port
    }

    port {
      name        = "websocket"
      protocol    = "TCP"
      port        = var.websocket_port
      target_port = var.websocket_port
    }

    # TODO session affinity
  }
}
