moved {
  from = kubernetes_namespace.logging
  to   = kubernetes_namespace_v1.logging
}

resource "kubernetes_namespace_v1" "logging" {
  metadata {
    name = var.namespace
  }
}
