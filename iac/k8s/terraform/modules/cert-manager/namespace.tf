moved {
  from = kubernetes_namespace.cert_manager
  to   = kubernetes_namespace_v1.cert_manager
}

resource "kubernetes_namespace_v1" "cert_manager" {
  metadata {
    name = var.namespace
  }
}