resource "kubernetes_namespace" "logging" {
  metadata {
    name = var.namespace
  }
}
