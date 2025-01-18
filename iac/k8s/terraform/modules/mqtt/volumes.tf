resource "kubernetes_persistent_volume" "mosquitto_data" {
  metadata {
    name = "${var.release_name}-data"
  }

  spec {
    capacity = {
      storage = "5Gi"
    }

    access_modes = ["ReadWriteOnce"]

    persistent_volume_source {
      host_path {
        path = "/mnt/data/${var.release_name}"
      }
    }
  }
}

resource "kubernetes_persistent_volume_claim" "mosquitto_data_claim" {
  metadata {
    name      = "${var.release_name}-data"
    namespace = var.namespace
  }

  spec {
    access_modes = ["ReadWriteOnce"]

    resources {
      requests = {
        storage = "5Gi"
      }
    }
  }
}
