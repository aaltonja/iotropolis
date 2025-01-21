resource "kubernetes_namespace" "hass" {
  metadata {
    name = var.namespace
  }
}