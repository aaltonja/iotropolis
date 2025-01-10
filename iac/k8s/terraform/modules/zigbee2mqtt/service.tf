resource "kubernetes_service" "zigbee2mqtt" {
  metadata {
    name      = "zigbee2mqtt"
    namespace = kubernetes_namespace.zigbee2mqtt.metadata.0.name
  }

  spec {
    selector = {
      app = "zigbee2mqtt"
    }

    port {
      port        = 8080
      target_port = 8080
    }

    type = "ClusterIP"
  }
}
