moved {
  from = kubernetes_namespace.nextcloud
  to   = kubernetes_namespace_v1.nextcloud
}

resource "kubernetes_namespace_v1" "nextcloud" {
  metadata {
    name = var.namespace
  }

}

resource "kubernetes_service_account_v1" "nextcloud" {
  metadata {
    name      = "nextcloud-app"
    namespace = kubernetes_namespace_v1.nextcloud.metadata[0].name
  }

  automount_service_account_token = false
}
