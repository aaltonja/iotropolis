moved {
  from = kubernetes_namespace.ingress_nginx
  to   = kubernetes_namespace_v1.ingress_nginx
}

resource "kubernetes_namespace_v1" "ingress_nginx" {
  metadata {
    name = var.namespace
  }
}