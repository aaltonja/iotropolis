moved {
  from = kubernetes_namespace.monitoring
  to   = kubernetes_namespace_v1.monitoring
}

resource "kubernetes_namespace_v1" "monitoring" {
  metadata {
    name = var.namespace
  }
}
