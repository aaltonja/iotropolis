provider "kubernetes" {
  config_path = var.kubeconfig_path
}

provider "helm" {
  kubernetes = {
    config_path = var.kubeconfig_path
  }
}

provider "kubectl" {
  config_path = var.kubeconfig_path
}

locals {
  mtls_endpoints = [
    "https://monitoring.${var.root_domain}",
    "https://z2m.${var.root_domain}",
  ]

  # Endpoints probed by blackbox-exporter and alerted on by Prometheus.
  # Add or remove URLs here as services are deployed or retired.
  monitored_endpoints = [
    "https://hass.${var.root_domain}",
    "https://nextcloud.${var.root_domain}",
    "https://z2m.${var.root_domain}",
    "https://monitoring.${var.root_domain}",
  ]
}

module "cert-manager" {
  source = "./modules/cert-manager"

  namespace    = var.cert_manager_namespace
  release_name = var.cert_manager_release_name

  cloudflare_dns_api_token = var.cloudflare_dns_api_token
  acme_email               = var.acme_email
}

module "load-balancer" {
  source = "./modules/load-balancer"

  namespace    = var.lb_namespace
  release_name = var.lb_release_name
  reserved_ip  = var.lb_reserved_ip
}

module "traefik" {
  source = "./modules/traefik"

  namespace      = var.traefik_namespace
  release_name   = var.traefik_release_name
  cluster_issuer = module.cert-manager.cluster_issuer
  root_domain    = var.root_domain

  depends_on = [module.cert-manager, module.load-balancer]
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
        {
          type  = "readwrite"
          topic = "homeassistant/#"
        }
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

  cluster_issuer = module.cert-manager.cluster_issuer

  root_domain = var.root_domain

  gui_auth_token = var.z2m_gui_auth_token

  gateway_name      = module.traefik.gateway_name
  gateway_namespace = module.traefik.gateway_namespace

  depends_on = [module.mqtt, module.traefik, module.homeassistant]
}

module "homeassistant" {
  source = "./modules/homeassistant"

  namespace    = "hass"
  release_name = "hass"

  cluster_issuer = module.cert-manager.cluster_issuer

  root_domain = var.root_domain

  gateway_name      = module.traefik.gateway_name
  gateway_namespace = module.traefik.gateway_namespace

  depends_on = [module.mqtt, module.traefik]
}

module "nextcloud" {
  source = "./modules/nextcloud"

  cluster_issuer = module.cert-manager.cluster_issuer

  root_domain = var.root_domain

  nextcloud_admin_password = var.nextcloud_admin_password
  nextcloud_db_password    = var.nextcloud_db_password
  redis_password           = var.nextcloud_redis_password

  gateway_name      = module.traefik.gateway_name
  gateway_namespace = module.traefik.gateway_namespace

  depends_on = [module.traefik, module.cert-manager]
}

module "blackbox-exporter" {
  source = "./modules/blackbox-exporter"

  targets                 = local.monitored_endpoints
  mtls_client_secret_name = "blackbox-monitoring-mtls"

  depends_on = [module.prometheus]
}

module "prometheus" {
  source = "./modules/prometheus"

  blackbox_targets     = local.monitored_endpoints
  blackbox_service_url = "http://blackbox-exporter-prometheus-blackbox-exporter.monitoring.svc.cluster.local:9115"
  blackbox_target_modules = {
    for target in local.mtls_endpoints : target => "http_2xx_mtls"
  }
  blackbox_denial_targets = local.mtls_endpoints

  depends_on = [module.cert-manager]
}

module "loki" {
  source = "./modules/loki"

  depends_on = [module.cert-manager]
}

module "grafana" {
  source = "./modules/grafana"

  admin_password     = var.grafana_admin_password
  prometheus_url     = module.prometheus.server_url
  loki_url           = module.loki.loki_url
  root_domain        = var.root_domain
  cluster_issuer     = module.cert-manager.cluster_issuer
  telegram_bot_token = var.telegram_bot_token
  telegram_chat_id   = var.telegram_chat_id

  gateway_name      = module.traefik.gateway_name
  gateway_namespace = module.traefik.gateway_namespace

  depends_on = [module.prometheus, module.loki, module.traefik]
}

module "uptime-kuma" {
  source = "./modules/uptime-kuma"

  namespace    = "uptime-kuma"
  release_name = "uptime-kuma"

  root_domain    = var.root_domain
  cluster_issuer = module.cert-manager.cluster_issuer

  gateway_name      = module.traefik.gateway_name
  gateway_namespace = module.traefik.gateway_namespace

  depends_on = [module.traefik, module.cert-manager]
}
