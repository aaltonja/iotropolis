resource "kubernetes_namespace" "nextcloud" {
  metadata {
    name = var.namespace
  }
}
