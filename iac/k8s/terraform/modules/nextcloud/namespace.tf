resource "kubernetes_namespace" "nextcloud" {
  metadata {
    name = var.namespace
  }

}

resource "kubernetes_service_account_v1" "nextcloud" {
  metadata {
    name      = "nextcloud-app"
    namespace = kubernetes_namespace.nextcloud.metadata[0].name
  }

  automount_service_account_token = false
}
