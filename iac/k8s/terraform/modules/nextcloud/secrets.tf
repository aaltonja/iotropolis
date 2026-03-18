resource "kubernetes_secret_v1" "nextcloud_credentials" {
  metadata {
    name      = "nextcloud-credentials"
    namespace = var.namespace
  }

  data = {
    nextcloud-username = var.nextcloud_admin_username
    nextcloud-password = var.nextcloud_admin_password
  }

  type = "Opaque"
}

resource "kubernetes_secret_v1" "nextcloud_db_credentials" {
  metadata {
    name      = "nextcloud-db-credentials"
    namespace = var.namespace
  }

  data = {
    password          = var.nextcloud_db_password
    postgres-password = var.nextcloud_db_password
  }

  type = "Opaque"
}

resource "kubernetes_secret_v1" "redis_credentials" {
  metadata {
    name      = "redis-credentials"
    namespace = var.namespace
  }

  data = {
    redis-password = var.redis_password
  }

  type = "Opaque"
}
