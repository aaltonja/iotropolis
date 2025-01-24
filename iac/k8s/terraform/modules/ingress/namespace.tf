resource "kubernetes_namespace" "ingress_nginx" {
  metadata {
    name = var.namespace
  }
}