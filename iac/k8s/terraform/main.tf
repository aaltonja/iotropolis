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
  mqtt_port    = var.mqtt_mqtt_port

  mosquitto_user_grants = [
    {
      user     = local.mosquitto_users.z2m.name
      password = local.mosquitto_users.z2m.password
      grants = [
        {
          type  = "readwrite"
          topic = "z2m/#"
        },
      ]
    },
    {
      user     = local.mosquitto_users.hass.name
      password = local.mosquitto_users.hass.password
      grants = [
        {
          type  = "readwrite"
          topic = "z2m/#"
        },
        {
          type  = "readwrite"
          topic = "homeassistant/#"
        }
      ]
    },
  ]
}

module "zigbee2mqtt" {
  source = "./modules/zigbee2mqtt"

  permit_join = var.zigbee_permit_join

  mqtt_config = {
    server     = "${var.mqtt_release_name}.${var.mqtt_namespace}.svc.cluster.local:${var.mqtt_mqtt_port}"
    base_topic = "z2m"
    user       = local.mosquitto_users.z2m.name
    password   = local.mosquitto_users.z2m.password
  }

  depends_on = [module.mqtt]
}

module "homeassistant" {
  source = "./modules/homeassistant"

  namespace    = "hass"
  release_name = "hass"
  mqtt_config = {
    server   = "${var.mqtt_release_name}.${var.mqtt_namespace}.svc.cluster.local:${var.mqtt_mqtt_port}"
    user     = local.mosquitto_users.hass.name
    password = local.mosquitto_users.hass.password
  }

  depends_on = [module.mqtt]
}

#module "grafana" {
#  source = "./modules/grafana"
#
#  namespace = kubernetes_namespace.monitoring.metadata.0.name
#  replicas  = var.grafana_replicas
#}