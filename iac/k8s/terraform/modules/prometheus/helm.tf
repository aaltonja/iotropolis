# prometheus-community/prometheus chart
# Deploys: Prometheus server, Alertmanager, node-exporter, kube-state-metrics
# Does NOT deploy: push-gateway (not needed for pull-based home setup)
#
# After first deploy, configure alert notifications via Grafana → Alerting → Contact points
# (email, Telegram, etc.) — much easier than editing alertmanager.yml here.

resource "helm_release" "prometheus" {
  name             = var.release_name
  namespace        = kubernetes_namespace_v1.monitoring.metadata[0].name
  create_namespace = false
  repository       = "https://prometheus-community.github.io/helm-charts"
  chart            = "prometheus"
  version          = "29.37.1"
  timeout          = 600

  values = [yamlencode({
    server = {
      retention = var.retention

      resources = {
        requests = {
          cpu    = "100m"
          memory = "256Mi"
        }
        limits = {
          cpu    = "500m"
          memory = "512Mi"
        }
      }

      persistentVolume = {
        enabled      = true
        size         = var.storage_size
        storageClass = "microk8s-hostpath"
      }

      global = {
        scrape_interval     = "30s"
        evaluation_interval = "30s"
      }
    }

    alertmanager = {
      enabled = true

      resources = {
        requests = {
          cpu    = "10m"
          memory = "32Mi"
        }
        limits = {
          cpu    = "50m"
          memory = "64Mi"
        }
      }

      persistence = {
        enabled      = true
        size         = "1Gi"
        storageClass = "microk8s-hostpath"
      }
    }

    # node-exporter: exposes host CPU / memory / disk / network metrics
    "prometheus-node-exporter" = {
      enabled = true

      # kernel_hung collector requires /proc/sys/kernel/hung_task_detect_count
      # which is not available on the Raspberry Pi 5 kernel — disable to suppress errors
      extraArgs = ["--no-collector.kernel_hung"]

      resources = {
        requests = {
          cpu    = "10m"
          memory = "32Mi"
        }
        limits = {
          cpu    = "50m"
          memory = "64Mi"
        }
      }
    }

    # kube-state-metrics: exposes pod/deployment/node state from the k8s API
    "kube-state-metrics" = {
      enabled = true

      resources = {
        requests = {
          cpu    = "10m"
          memory = "32Mi"
        }
        limits = {
          cpu    = "50m"
          memory = "64Mi"
        }
      }
    }

    "prometheus-pushgateway" = {
      enabled = false
    }

    # -------------------------------------------------------------------------
    # Blackbox-exporter scrape config
    # -------------------------------------------------------------------------
    extraScrapeConfigs = length(var.blackbox_targets) + length(var.blackbox_denial_targets) > 0 ? yamlencode(concat(
      length(var.blackbox_targets) > 0 ? [
        {
          job_name     = "blackbox-http"
          metrics_path = "/probe"
          params       = { module = ["http_2xx"] }
          static_configs = [
            for target in var.blackbox_targets : {
              targets = [target]
              labels = {
                __param_module = lookup(var.blackbox_target_modules, target, "http_2xx")
              }
            }
          ]
          relabel_configs = [
            {
              source_labels = ["__address__"]
              target_label  = "__param_target"
            },
            {
              source_labels = ["__param_target"]
              target_label  = "instance"
            },
            {
              target_label = "__address__"
              replacement  = replace(var.blackbox_service_url, "http://", "")
            }
          ]
        }
      ] : [],
      length(var.blackbox_denial_targets) > 0 ? [{
        job_name       = "blackbox-mtls-denial"
        metrics_path   = "/probe"
        params         = { module = ["http_403"] }
        static_configs = [{ targets = var.blackbox_denial_targets }]
        relabel_configs = [
          {
            source_labels = ["__address__"]
            target_label  = "__param_target"
          },
          {
            source_labels = ["__param_target"]
            target_label  = "instance"
          },
          {
            target_label = "__address__"
            replacement  = replace(var.blackbox_service_url, "http://", "")
          }
        ]
      }] : []
    )) : ""

    # -------------------------------------------------------------------------
    # Alert rules — managed by Grafana (grafana module, rules.yaml) so that
    # all notifications route through the single Grafana → Telegram pipeline.
    # Keeping an empty groups list here prevents Prometheus from evaluating
    # duplicate rules and sending them into the Alertmanager null receiver.
    # -------------------------------------------------------------------------
    serverFiles = {
      "alerting_rules.yml" = {
        groups = []
      }
    }

    # -------------------------------------------------------------------------
    # Alertmanager config — null receiver by default (alerts are visible in
    # the Alertmanager UI and Grafana). To receive notifications, configure a
    # contact point in Grafana → Alerting → Contact points instead of editing
    # this file (Grafana's UI supports Telegram, email, Slack, etc.).
    # -------------------------------------------------------------------------
    alertmanagerFiles = {
      "alertmanager.yml" = {
        global = {
          resolve_timeout = "5m"
        }
        route = {
          receiver        = "null"
          group_by        = ["alertname", "namespace"]
          group_wait      = "10s"
          group_interval  = "10m"
          repeat_interval = "12h"
        }
        receivers = [
          {
            name = "null"
          }
        ]
      }
    }
  })]
}
