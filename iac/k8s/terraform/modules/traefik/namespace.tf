moved {
  from = kubernetes_namespace.traefik
  to   = kubernetes_namespace_v1.traefik
}

resource "kubernetes_namespace_v1" "traefik" {
  metadata {
    name = var.namespace
  }
}
