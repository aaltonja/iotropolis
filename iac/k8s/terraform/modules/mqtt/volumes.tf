resource "kubernetes_persistent_volume" "mosquitto_data" {
  metadata {
    name = "${var.release_name}-data"
  }

  spec {
    capacity = {
      storage = "1Gi"
    }

    access_modes = ["ReadWriteOnce"]

    persistent_volume_source {
      host_path {
        path = "/mnt/data/${release_name}"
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
        storage = "1Gi"
      }
    }
  }
}

resource "kubernetes_persistent_volume" "mosquitto_logs" {
  metadata {
    name = "${var.release_name}-logs"
  }

  spec {
    capacity = {
      storage = "1Gi"
    }

    access_modes = ["ReadWriteOnce"]

    persistent_volume_source {
      host_path {
        path = "/mnt/logs/${release_name}"
      }
    }
  }
}

resource "kubernetes_persistent_volume_claim" "mosquitto_logs_claim" {
  metadata {
    name      = "${var.release_name}-logs"
    namespace = var.namespace
  }

  spec {
    access_modes = ["ReadWriteOnce"]

    resources {
      requests = {
        storage = "1Gi"
      }
    }
  }
}
