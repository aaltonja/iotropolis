resource "kubernetes_config_map_v1" "mosquitto_config" {
  metadata {
    name      = "${var.release_name}-config"
    namespace = var.namespace
  }

  # TODO narrow log_type to only what is needed
  # TODO perhaps no connetion_messages?
  # TODO stdout or file for logs?
  data = {
    "mosquitto.conf" = <<-EOT
      persistence true
      persistence_location /${var.release_name}/data/
      log_dest stdout
      allow_anonymous false
      password_file /${var.release_name}/config/passwords_hashed/passwords_hashed.txt
      acl_file /${var.release_name}/config/mosquitto.acl
      listener ${var.mqtt_port}
      protocol mqtt
      listener ${var.websocket_port}
      protocol websockets
      log_type error
      log_type warning
      log_type notice
      connection_messages false
      log_timestamp true
    EOT
  }
}

resource "kubernetes_config_map_v1" "mosquitto_acl" {
  metadata {
    name      = "${var.release_name}-acl"
    namespace = var.namespace
  }

  data = {
    "mosquitto.acl" = join("\n", concat(
      flatten([
        for user in var.mosquitto_user_grants : [
          for grant in user.grants : <<-EOT
            user ${user.user}
            topic ${grant.type} ${grant.topic}
          EOT
        ]
      ]),
      [
        "",
        "# Deny everything else by default",
        "topic deny #",
        ""
      ]
    ))
  }
}
