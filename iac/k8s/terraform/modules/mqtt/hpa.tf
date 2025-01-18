resource "kubernetes_horizontal_pod_autoscaler_v2" "mosquitto" {
  metadata {
    name      = var.release_name
    namespace = var.namespace
  }

  spec {
    scale_target_ref {
      api_version = "apps/v1"
      kind        = "Deployment"
      name        = var.release_name
    }

    min_replicas = var.replicas
    max_replicas = var.replicas > 3 ? 3 : var.replicas

    metric {
      type = "Resource"
      resource {
        name = "cpu"
        target {
          type                = "Utilization"
          average_utilization = 80
        }
      }
    }

    metric {
      type = "Resource"
      resource {
        name = "memory"
        target {
          type                = "Utilization"
          average_utilization = 80
        }
      }
    }
  }
}