provider "kubernetes" {
  config_path = var.kubeconfig_path
}

provider "helm" {
  kubernetes {
    config_path = var.kubeconfig_path
  }
}

module "mqtt" {
  source = "./modules/mqtt"

  namespace    = var.mqtt_namespace
  release_name = var.mqtt_release_name
  replicas     = 1

  mosquitto_user_grants = [
    {
      user     = local.mosquitto_users.zigbee2mqtt.name
      password = local.mosquitto_users.zigbee2mqtt.password
      grants = [
        {
          type  = "readwrite"
          topic = "zigbee2mqtt/#"
        },
      ]
      mqtt_port = var.mqtt_mqtt_port
    },
  ]
}

module "zigbee2mqtt" {
  source = "./modules/zigbee2mqtt"

  permit_join = var.zigbee_permit_join

  mqtt_config = {
    server     = "${var.mqtt_release_name}.${var.mqtt_namespace}.svc.cluster.local:${var.mqtt_mqtt_port}"
    base_topic = "zigbee2mqtt"
    user       = local.mosquitto_users.zigbee2mqtt.name
    password   = local.mosquitto_users.zigbee2mqtt.password
  }

  depends_on = [module.mqtt]
}

#module "grafana" {
#  source = "./modules/grafana"
#
#  namespace = kubernetes_namespace.monitoring.metadata.0.name
#  replicas  = var.grafana_replicas
#}