resource "kubernetes_namespace" "uptime_kuma" {
  metadata {
    name = var.namespace
  }
}
