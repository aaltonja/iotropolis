resource "kubernetes_secret_v1" "mosquitto_passwords" {
  metadata {
    name      = "${var.release_name}-passwords"
    namespace = var.namespace
  }

  type = "Opaque"

  data = {
    "passwords.txt" = join("\n", [
      for user in var.mosquitto_user_grants : "${user.user}:${user.password}"
    ])
  }
}