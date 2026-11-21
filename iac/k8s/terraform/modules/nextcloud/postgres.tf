resource "kubernetes_stateful_set_v1" "nextcloud_db" {
  metadata {
    name      = "nextcloud-db"
    namespace = var.namespace
    labels = {
      app = "nextcloud-db"
    }
  }

  spec {
    service_name = "nextcloud-db"
    replicas     = 1

    selector {
      match_labels = {
        app = "nextcloud-db"
      }
    }

    template {
      metadata {
        labels = {
          app = "nextcloud-db"
        }
      }

      spec {
        container {
          name  = "postgres"
          image = "postgres:19"

          port {
            container_port = 5432
          }

          env {
            name  = "POSTGRES_DB"
            value = "nextcloud"
          }

          env {
            name  = "POSTGRES_USER"
            value = "nextcloud"
          }

          env {
            name = "POSTGRES_PASSWORD"
            value_from {
              secret_key_ref {
                name = kubernetes_secret_v1.nextcloud_db_credentials.metadata.0.name
                key  = "password"
              }
            }
          }

          env {
            name  = "PGDATA"
            value = "/var/lib/postgresql/data/pgdata"
          }

          resources {
            requests = {
              cpu    = "100m"
              memory = "128Mi"
            }
            limits = {
              cpu    = "500m"
              memory = "512Mi"
            }
          }

          readiness_probe {
            exec {
              command = ["pg_isready", "-U", "nextcloud"]
            }
            initial_delay_seconds = 5
            period_seconds        = 10
            failure_threshold     = 3
          }

          liveness_probe {
            exec {
              command = ["pg_isready", "-U", "nextcloud"]
            }
            initial_delay_seconds = 30
            period_seconds        = 20
            failure_threshold     = 3
          }

          volume_mount {
            name       = "data"
            mount_path = "/var/lib/postgresql/data"
          }
        }
      }
    }

    volume_claim_template {
      metadata {
        name = "data"
      }

      spec {
        access_modes       = ["ReadWriteOnce"]
        storage_class_name = "microk8s-hostpath"

        resources {
          requests = {
            storage = "5Gi"
          }
        }
      }
    }
  }
}

resource "kubernetes_service_v1" "nextcloud_db" {
  metadata {
    name      = "nextcloud-db"
    namespace = var.namespace
  }

  spec {
    selector = {
      app = "nextcloud-db"
    }

    port {
      port        = 5432
      target_port = 5432
    }

    type = "ClusterIP"
  }
}
