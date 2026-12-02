mock_provider "helm" {}
mock_provider "kubernetes" {}

run "exporter_mtls" {
  command = plan

  module {
    source = "./modules/blackbox-exporter"
  }

  variables {
    targets                 = ["https://monitoring.example.com"]
    mtls_client_secret_name = "blackbox-monitoring-mtls"
  }

  assert {
    condition = yamldecode(helm_release.blackbox_exporter.values[0]).podSecurityContext.fsGroup == 1000 && yamldecode(helm_release.blackbox_exporter.values[0]).extraSecretMounts == [{
      name        = "mtls-client"
      mountPath   = "/etc/blackbox-exporter/mtls"
      secretName  = "blackbox-monitoring-mtls"
      readOnly    = true
      defaultMode = 288
    }]
    error_message = "The existing client Secret must be mounted read-only with restricted permissions."
  }

  assert {
    condition = (
      yamldecode(helm_release.blackbox_exporter.values[0]).config.modules.http_2xx_mtls.http.tls_config == {
        insecure_skip_verify = false
        cert_file            = "/etc/blackbox-exporter/mtls/tls.crt"
        key_file             = "/etc/blackbox-exporter/mtls/tls.key"
      } &&
      yamldecode(helm_release.blackbox_exporter.values[0]).config.modules.http_2xx.http.tls_config == {
        insecure_skip_verify = false
      }
    )
    error_message = "Only the mTLS module must present a client certificate; both modules must verify server TLS."
  }

  assert {
    condition = (
      yamldecode(helm_release.blackbox_exporter.values[0]).config.modules.http_403.http.valid_status_codes == [403] &&
      yamldecode(helm_release.blackbox_exporter.values[0]).config.modules.http_403.http.follow_redirects == false &&
      yamldecode(helm_release.blackbox_exporter.values[0]).config.modules.http_403.http.tls_config == {
        insecure_skip_verify = false
      }
    )
    error_message = "The denial module must accept only 403, reject redirects, verify TLS, and send no client certificate."
  }
}

run "exporter_without_mtls" {
  command = plan

  module {
    source = "./modules/blackbox-exporter"
  }

  variables {
    targets = []
  }

  assert {
    condition = (
      length(yamldecode(helm_release.blackbox_exporter.values[0]).extraSecretMounts) == 0 &&
      keys(yamldecode(helm_release.blackbox_exporter.values[0]).config.modules) == ["http_2xx", "http_403"]
    )
    error_message = "Without a client Secret, the exporter must retain its original unauthenticated configuration."
  }

}

run "denial_probes" {
  command = plan

  module {
    source = "./modules/prometheus"
  }

  variables {
    blackbox_targets        = ["https://hass.example.com"]
    blackbox_denial_targets = ["https://monitoring.example.com", "https://z2m.example.com"]
    blackbox_service_url    = "http://blackbox-exporter:9115"
  }

  assert {
    condition = (
      length(yamldecode(yamldecode(helm_release.prometheus.values[0]).extraScrapeConfigs)) == 2 &&
      yamldecode(yamldecode(helm_release.prometheus.values[0]).extraScrapeConfigs)[1].job_name == "blackbox-mtls-denial" &&
      yamldecode(yamldecode(helm_release.prometheus.values[0]).extraScrapeConfigs)[1].params.module == ["http_403"] &&
      yamldecode(yamldecode(helm_release.prometheus.values[0]).extraScrapeConfigs)[1].static_configs[0].targets == ["https://monitoring.example.com", "https://z2m.example.com"]
    )
    error_message = "Certificate-free checks must use a separate job and the 403-only module for both protected endpoints."
  }
}
run "per_target_modules" {
  command = plan

  module {
    source = "./modules/prometheus"
  }

  variables {
    blackbox_targets = [
      "https://hass.example.com",
      "https://monitoring.example.com",
      "https://z2m.example.com",
    ]
    blackbox_service_url = "http://blackbox-exporter:9115"
    blackbox_target_modules = {
      "https://monitoring.example.com" = "http_2xx_mtls"
      "https://z2m.example.com"        = "http_2xx_mtls"
    }
  }

  assert {
    condition = yamldecode(yamldecode(helm_release.prometheus.values[0]).extraScrapeConfigs)[0].static_configs == [
      {
        targets = ["https://hass.example.com"]
        labels  = { __param_module = "http_2xx" }
      },
      {
        targets = ["https://monitoring.example.com"]
        labels  = { __param_module = "http_2xx_mtls" }
      },
      {
        targets = ["https://z2m.example.com"]
        labels  = { __param_module = "http_2xx_mtls" }
      },
    ]
    error_message = "Monitoring and Z2M must select the authenticated module while other endpoints retain http_2xx."
  }

  assert {
    condition = (
      yamldecode(yamldecode(helm_release.prometheus.values[0]).extraScrapeConfigs)[0].job_name == "blackbox-http" &&
      yamldecode(yamldecode(helm_release.prometheus.values[0]).extraScrapeConfigs)[0].relabel_configs[1].target_label == "instance"
    )
    error_message = "Existing alert and dashboard job/instance labels must be preserved."
  }
}

run "default_target_module" {
  command = plan

  module {
    source = "./modules/prometheus"
  }

  variables {
    blackbox_targets     = ["https://hass.example.com"]
    blackbox_service_url = "http://blackbox-exporter:9115"
  }

  assert {
    condition     = yamldecode(yamldecode(helm_release.prometheus.values[0]).extraScrapeConfigs)[0].static_configs[0].labels.__param_module == "http_2xx"
    error_message = "Existing callers without overrides must continue to use http_2xx."
  }
}

run "no_targets" {
  command = plan

  module {
    source = "./modules/prometheus"
  }

  assert {
    condition     = yamldecode(helm_release.prometheus.values[0]).extraScrapeConfigs == ""
    error_message = "Without endpoints, no blackbox scrape job should be generated."
  }
}

run "protection_alert" {
  command = plan

  module {
    source = "./modules/grafana"
  }

  variables {
    admin_password     = "test-only"
    prometheus_url     = "http://prometheus:80"
    loki_url           = "http://loki:3100"
    root_domain        = "example.com"
    cluster_issuer     = "test-issuer"
    telegram_bot_token = "test-only"
    telegram_chat_id   = "test-only"
  }

  assert {
    condition = alltrue(flatten([
      for group in yamldecode(helm_release.grafana.values[0]).alerting["rules.yaml"].groups : [
        for rule in group.rules :
        rule.data[0].model.expr == "probe_success{job=\"blackbox-http\"}"
        if rule.uid == "infra-endpoint-down"
      ]
    ]))
    error_message = "Uptime alerts must not evaluate the denial job."
  }

  assert {
    condition = length(flatten([
      for group in yamldecode(helm_release.grafana.values[0]).alerting["rules.yaml"].groups : [
        for rule in group.rules : rule.uid
        if rule.uid == "infra-mtls-protection" &&
        rule.for == "2m" &&
        rule.labels.severity == "critical" &&
        rule.data[0].model.expr == "min by (instance) (probe_success{job=\"blackbox-mtls-denial\"} or up{job=\"blackbox-mtls-denial\"})" &&
        rule.data[2].model.conditions[0].evaluator.type == "lt" &&
        rule.data[2].model.conditions[0].evaluator.params == [1]
      ]
    ])) == 1
    error_message = "A dedicated critical protection alert must detect failed denial probes and failed scrapes after two minutes."
  }

  assert {
    condition = length(flatten([
      for group in yamldecode(helm_release.grafana.values[0]).alerting["rules.yaml"].groups : [
        for rule in group.rules : rule.uid
        if contains(["pod-error-logs", "pod-fatal-logs"], rule.uid) &&
        strcontains(rule.data[0].model.expr, "namespace!~\"grafana|logging|traefik\"")
      ]
    ])) == 2
    error_message = "Both pod log alerts must exclude the Traefik namespace."
  }
}
