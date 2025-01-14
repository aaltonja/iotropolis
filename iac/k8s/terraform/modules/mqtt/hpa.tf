resource "kubernetes_manifest" "mosquitto_hpa" {
  manifest = yamldecode(templatefile("${path.module}/hpa.yaml", {
    release_name                      = var.release_name
    namespace                         = kubernetes_namespace.mosquitto.metadata[0].name
    min_replicas                      = var.replicas
    max_replicas                      = var.replicas > 3 ? 3 : var.replicas
    target_cpu_utilization_percentage = 80
  }))
}
