moved {
  from = kubernetes_namespace.grafana
  to   = kubernetes_namespace_v1.grafana
}

resource "kubernetes_namespace_v1" "grafana" {
  metadata {
    name = var.namespace
  }
}
