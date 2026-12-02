mock_provider "helm" {}
mock_provider "kubernetes" {}
mock_provider "kubectl" {}

run "homeassistant_httproute" {
  command = plan

  module {
    source = "./modules/homeassistant"
  }

  variables {
    cluster_issuer = "test-issuer"
    root_domain    = "example.com"
  }

  assert {
    condition = (
      yamldecode(kubectl_manifest.httproute.yaml_body).kind == "HTTPRoute" &&
      yamldecode(kubectl_manifest.httproute.yaml_body).spec.parentRefs[0].name == "traefik-gateway" &&
      yamldecode(kubectl_manifest.httproute.yaml_body).spec.parentRefs[0].namespace == "traefik" &&
      yamldecode(kubectl_manifest.httproute.yaml_body).spec.parentRefs[0].sectionName == "websecure" &&
      yamldecode(kubectl_manifest.httproute.yaml_body).spec.rules[0].backendRefs[0].port == 8080
    )
    error_message = "Home Assistant must route through the Traefik HTTPS listener."
  }

  assert {
    condition     = yamldecode(helm_release.hass.values[0]).ingress.enabled == false
    error_message = "Home Assistant's chart-managed Ingress must be disabled."
  }
}

run "nextcloud_httproute" {
  command = plan

  module {
    source = "./modules/nextcloud"
  }

  variables {
    cluster_issuer           = "test-issuer"
    root_domain              = "example.com"
    nextcloud_admin_password = "test-only"
    nextcloud_db_password    = "test-only"
    redis_password           = "test-only"
  }

  assert {
    condition = (
      yamldecode(kubectl_manifest.httproute.yaml_body).kind == "HTTPRoute" &&
      yamldecode(kubectl_manifest.httproute.yaml_body).spec.parentRefs[0].name == "traefik-gateway" &&
      yamldecode(kubectl_manifest.httproute.yaml_body).spec.parentRefs[0].namespace == "traefik" &&
      yamldecode(kubectl_manifest.httproute.yaml_body).spec.parentRefs[0].sectionName == "websecure" &&
      yamldecode(kubectl_manifest.httproute.yaml_body).spec.rules[0].backendRefs[0].port == 8080
    )
    error_message = "Nextcloud must route through the Traefik HTTPS listener to Service port 8080."
  }

  assert {
    condition     = yamldecode(helm_release.nextcloud.values[0]).ingress.enabled == false
    error_message = "Nextcloud's chart-managed Ingress must be disabled."
  }
}

run "zigbee2mqtt_httproute" {
  command = plan

  module {
    source = "./modules/zigbee2mqtt"
  }

  variables {
    cluster_issuer = "test-issuer"
    root_domain    = "example.com"
    gui_auth_token = "test-only"
    mqtt_config = {
      server     = "mqtt.example.com:1883"
      base_topic = "z2m"
      user       = "test-user"
      password   = "test-only"
    }
  }

  assert {
    condition = (
      yamldecode(kubectl_manifest.httproute.yaml_body).kind == "HTTPRoute" &&
      yamldecode(kubectl_manifest.httproute.yaml_body).spec.parentRefs[0].name == "traefik-gateway" &&
      yamldecode(kubectl_manifest.httproute.yaml_body).spec.parentRefs[0].namespace == "traefik" &&
      yamldecode(kubectl_manifest.httproute.yaml_body).spec.parentRefs[0].sectionName == "websecure"
    )
    error_message = "Zigbee2MQTT must route through the Traefik HTTPS listener."
  }

  assert {
    condition     = yamldecode(helm_release.zigbee2mqtt.values[0]).ingress.enabled == false
    error_message = "Zigbee2MQTT's chart-managed Ingress must be disabled."
  }
}

run "grafana_httproute" {
  command = plan

  module {
    source = "./modules/grafana"
  }

  variables {
    admin_password     = "test-only"
    prometheus_url     = "http://prometheus.example.com"
    loki_url           = "http://loki.example.com"
    root_domain        = "example.com"
    cluster_issuer     = "test-issuer"
    telegram_bot_token = "test-only"
    telegram_chat_id   = "test-chat"
  }

  assert {
    condition = (
      yamldecode(kubectl_manifest.httproute.yaml_body).kind == "HTTPRoute" &&
      yamldecode(kubectl_manifest.httproute.yaml_body).spec.parentRefs[0].name == "traefik-gateway" &&
      yamldecode(kubectl_manifest.httproute.yaml_body).spec.parentRefs[0].namespace == "traefik" &&
      yamldecode(kubectl_manifest.httproute.yaml_body).spec.parentRefs[0].sectionName == "websecure"
    )
    error_message = "Grafana must route through the Traefik HTTPS listener."
  }

  assert {
    condition     = yamldecode(helm_release.grafana.values[0]).ingress.enabled == false
    error_message = "Grafana's chart-managed Ingress must be disabled."
  }
}

run "uptime_kuma_httproute" {
  command = plan

  module {
    source = "./modules/uptime-kuma"
  }

  variables {
    root_domain    = "example.com"
    cluster_issuer = "test-issuer"
  }

  assert {
    condition = (
      yamldecode(kubectl_manifest.httproute.yaml_body).kind == "HTTPRoute" &&
      yamldecode(kubectl_manifest.httproute.yaml_body).spec.parentRefs[0].name == "traefik-gateway" &&
      yamldecode(kubectl_manifest.httproute.yaml_body).spec.parentRefs[0].namespace == "traefik" &&
      yamldecode(kubectl_manifest.httproute.yaml_body).spec.parentRefs[0].sectionName == "websecure"
    )
    error_message = "Uptime Kuma must route through the Traefik HTTPS listener."
  }

  assert {
    condition     = yamldecode(helm_release.uptime_kuma.values[0]).ingress.enabled == false
    error_message = "Uptime Kuma's chart-managed Ingress must be disabled."
  }
}
