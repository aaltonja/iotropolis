resource "kubernetes_namespace" "mosquitto" {
  metadata {
    name = "mosquitto"
  }
}