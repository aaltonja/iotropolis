resource "kubernetes_namespace" "metallb" {
  metadata {
    name = var.namespace
  }
}