moved {
  from = kubernetes_namespace.mosquitto
  to   = kubernetes_namespace_v1.mosquitto
}

resource "kubernetes_namespace_v1" "mosquitto" {
  metadata {
    name = var.namespace
  }
}