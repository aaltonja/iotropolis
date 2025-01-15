resource "kubernetes_deployment_v1" "mosquitto" {
  metadata {
    name      = var.release_name
    namespace = var.namespace
  }

  spec {
    replicas = var.replicas

    selector {
      match_labels = {
        app = var.release_name
      }
    }

    template {
      metadata {
        labels = {
          app = var.release_name
        }
      }

      spec {
        container {
          name  = "mosquitto"
          image = var.image_tag

          port {
            container_port = var.mqtt_port
          }

          port {
            container_port = var.websocket_port
          }

          volume_mount {
            mount_path = "/mosquitto/config"
            name       = "mosquitto-config"
            sub_path   = "mosquitto.conf"
          }

          volume_mount {
            mount_path = "/mosquitto/config"
            name       = "mosquitto-acl"
            sub_path   = "mosquitto.acl"
          }

          volume_mount {
            mount_path = "/mosquitto/config"
            name       = "mosquitto-passwords"
            sub_path   = "passwords"
          }

          volume_mount {
            mount_path = "/mosquitto/data"
            name       = "mosquitto-data"
          }

          volume_mount {
            mount_path = "/mosquitto/log"
            name       = "mosquitto-logs"
          }
        }

        volume {
          name = "mosquitto-config"
          config_map {
            name = "${var.release_name}-config"
          }
        }

        volume {
          name = "mosquitto-acl"
          config_map {
            name = "${var.release_name}-acl"
          }
        }

        volume {
          name = "mosquitto-passwords"
          secret {
            secret_name = "${var.release_name}-passwords"
          }
        }

        volume {
          name = "mosquitto-data"
          persistent_volume_claim {
            claim_name = "${var.release_name}-data"
          }
        }

        volume {
          name = "mosquitto-logs"
          persistent_volume_claim {
            claim_name = "${var.release_name}-logs"
          }
        }
      }
    }
  }
}
