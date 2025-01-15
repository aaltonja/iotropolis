resource "kubernetes_config_map_v1" "mosquitto_config" {
  metadata {
    name      = "${var.release_name}-config"
    namespace = var.namespace
  }

  data = {
    "mosquitto.conf" = <<-EOT
      persistence true
      persistence_location /${release_name}/data/
      log_dest file $/${release_name}/log/${release_name}.log
      allow_anonymous false
      password_file /mosquitto/config/passwords
      acl_file /mosquitto/config/mosquitto.acl
      listener ${var.mqtt_port}
      listener ${var.websocket_port}
      protocol websockets
      log_type all
      connection_messages true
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
    "mosquitto.acl" = local.acl_file_content
  }
}
