resource "kubernetes_deployment" "zigbee2mqtt" {
  metadata {
    name = "zigbee2mqtt"
    namespace = kubernetes_namespace.zigbee2mqtt.metadata.0.name
  }

  spec {
    replicas = 1

    selector {
      match_labels = {
        app = "zigbee2mqtt"
      }
    }

    template {
      metadata {
        labels = {
          app = "zigbee2mqtt"
        }
      }

      spec {
        container {
          name = "zigbee2mqtt"
          image = "koenkk/zigbee2mqtt:latest"

          volume_mount {
            name       = "config"
            mount_path = "/app/data"
          }

          # Uncomment when hardware is available
          # volume_mount {
          #   name       = "zigbee-dongle"
          #   mount_path = "/dev/ttyACM0"
          # }

          env {
            name  = "TZ"
            value = "UTC"
          }
        }

        volume {
          name = "config"
          config_map {
            name = kubernetes_config_map.zigbee2mqtt_config.metadata[0].name
          }
        }

        # Uncomment when hardware is available
        # volume {
        #   name = "zigbee-dongle"
        #   host_path {
        #     path = "/dev/ttyACM0"
        #     type = "CharDevice"
        #   }
        # }
        
      }
    }
  }
  
}