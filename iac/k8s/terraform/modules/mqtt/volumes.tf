resource "kubernetes_manifest" "mosquitto_volumes" {
  manifest = yamldecode(templatefile("${path.module}/volumes.yaml", {
    namespace    = kubernetes_namespace.mosquitto.metadata[0].name
    release_name = var.release_name
    data_path    = "/mnt/data/${release_name}"
    logs_path    = "/mnt/logs/${release_name}"
  }))
}
