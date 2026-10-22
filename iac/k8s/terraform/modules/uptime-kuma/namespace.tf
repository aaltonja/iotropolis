moved {
  from = kubernetes_namespace.uptime_kuma
  to   = kubernetes_namespace_v1.uptime_kuma
}

resource "kubernetes_namespace_v1" "uptime_kuma" {
  metadata {
    name = var.namespace
  }
}
