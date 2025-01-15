resource "kubernetes_namespace" "mosquitto" {
  metadata {
    name = var.namespace
  }
}