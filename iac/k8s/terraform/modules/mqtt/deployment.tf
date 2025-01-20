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
        annotations = {
          "checksum/config"    = "${base64sha256(kubernetes_config_map_v1.mosquitto_config.data["mosquitto.conf"])}"
          "checksum/acl"       = "${base64sha256(kubernetes_config_map_v1.mosquitto_acl.data["mosquitto.acl"])}"
          "checksum/passwords" = "${base64sha256(kubernetes_secret_v1.mosquitto_passwords.data["passwords.txt"])}"
        }
      }

      spec {
        security_context {
          run_as_user  = 1000
          run_as_group = 1000
          fs_group     = 1000
        }
        init_container {
          name  = "generate-hashed-passwords"
          image = "eclipse-mosquitto:${var.image_tag}" # You can use any image with `mosquitto_passwd`
          command = [
            "/bin/sh", "-c",
            "cp /mosquitto/config/passwords.txt /mosquitto/config/passwords_hashed/passwords_hashed.txt && mosquitto_passwd -U /mosquitto/config/passwords_hashed/passwords_hashed.txt && chmod 0700 /mosquitto/config/passwords_hashed/passwords_hashed.txt"
          ]


          volume_mount {
            mount_path = "/mosquitto/config/passwords.txt"
            name       = "${var.release_name}-passwords"
            sub_path   = "passwords.txt"
          }

          volume_mount {
            mount_path = "/mosquitto/config/passwords_hashed"
            name       = "${var.release_name}-passwords-hashed"
          }
        }

        container {
          name  = "mosquitto"
          image = "eclipse-mosquitto:${var.image_tag}"

          port {
            container_port = var.mqtt_port
          }

          port {
            container_port = var.websocket_port
          }

          readiness_probe {
            tcp_socket {
              port = var.mqtt_port
            }
            initial_delay_seconds = 10
            period_seconds        = 5
            failure_threshold     = 3
            success_threshold     = 1
          }

          liveness_probe {
            tcp_socket {
              port = var.mqtt_port
            }
            initial_delay_seconds = 15
            period_seconds        = 20
            failure_threshold     = 3
            success_threshold     = 1
          }

          resources {
            requests = {
              cpu    = "50m"
              memory = "128Mi"
            }
            limits = {
              cpu    = "100m"
              memory = "256Mi"
            }
          }

          volume_mount {
            mount_path = "/${var.release_name}/config/mosquitto.conf"
            sub_path   = "mosquitto.conf"
            name       = "${var.release_name}-config"
          }

          volume_mount {
            mount_path = "/${var.release_name}/config/mosquitto.acl"
            sub_path   = "mosquitto.acl"
            name       = "${var.release_name}-acl"
          }

          volume_mount {
            mount_path = "/mosquitto/config/passwords_hashed/passwords_hashed.txt"
            name       = "${var.release_name}-passwords-hashed"
            sub_path   = "passwords_hashed.txt"
          }

          volume_mount {
            mount_path = "/${var.release_name}/data/"
            name       = "${var.release_name}-data"
          }
        }

        restart_policy = "Always"

        volume {
          name = "${var.release_name}-config"
          config_map {
            name = "${var.release_name}-config"
          }
        }

        volume {
          name = "${var.release_name}-acl"
          config_map {
            name         = "${var.release_name}-acl"
            default_mode = "0700"
          }
        }

        volume {
          name = "${var.release_name}-passwords"
          secret {
            secret_name  = "${var.release_name}-passwords"
            default_mode = "0700"
          }
        }

        volume {
          name = "${var.release_name}-passwords-hashed"
          empty_dir {}
        }

        volume {
          name = "${var.release_name}-data"
          persistent_volume_claim {
            claim_name = "${var.release_name}-data"
          }
        }
      }
    }
  }
}
