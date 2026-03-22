# prometheus-community/prometheus chart
# Deploys: Prometheus server, Alertmanager, node-exporter, kube-state-metrics
# Does NOT deploy: push-gateway (not needed for pull-based home setup)
#
# After first deploy, configure alert notifications via Grafana → Alerting → Contact points
# (email, Telegram, etc.) — much easier than editing alertmanager.yml here.

resource "helm_release" "prometheus" {
  name             = var.release_name
  namespace        = kubernetes_namespace.monitoring.metadata[0].name
  create_namespace = false
  repository       = "https://prometheus-community.github.io/helm-charts"
  chart            = "prometheus"
  version          = "28.14.0"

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
    extraScrapeConfigs = length(var.blackbox_targets) > 0 ? yamlencode([
      {
        job_name        = "blackbox-http"
        metrics_path    = "/probe"
        params          = { module = ["http_2xx"] }
        static_configs  = [{ targets = var.blackbox_targets }]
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
    ]) : ""

    # -------------------------------------------------------------------------
    # Alert rules
    # -------------------------------------------------------------------------
    serverFiles = {
      "alerting_rules.yml" = {
        groups = [
          {
            name = "node"
            rules = [
              {
                alert = "HighDiskUsage"
                expr  = "(node_filesystem_avail_bytes{mountpoint=\"/\"} / node_filesystem_size_bytes{mountpoint=\"/\"}) < 0.20"
                for   = "5m"
                labels = {
                  severity = "warning"
                }
                annotations = {
                  summary     = "Low disk space on {{ $labels.instance }}"
                  description = "Root filesystem is {{ $value | humanizePercentage }} free (threshold: 20%)"
                }
              },
              {
                alert = "HighMemoryUsage"
                expr  = "(1 - (node_memory_MemAvailable_bytes / node_memory_MemTotal_bytes)) > 0.85"
                for   = "10m"
                labels = {
                  severity = "warning"
                }
                annotations = {
                  summary     = "High memory usage on {{ $labels.instance }}"
                  description = "Memory usage is at {{ $value | humanizePercentage }} and has been above 85% for over 10 minutes"
                }
              },
              {
                alert = "HighCpuLoad"
                expr  = "avg(rate(node_cpu_seconds_total{mode=\"idle\"}[5m])) < 0.10"
                for   = "15m"
                labels = {
                  severity = "warning"
                }
                annotations = {
                  summary     = "High CPU load on {{ $labels.instance }}"
                  description = "CPU is only {{ $value | humanizePercentage }} idle — system has been under heavy load for 15 minutes (threshold: 10% idle)"
                }
              },
            ]
          },
          {
            name = "kubernetes"
            rules = [
              {
                alert = "PodCrashLooping"
                expr  = "rate(kube_pod_container_status_restarts_total[15m]) * 60 * 5 > 0"
                for   = "5m"
                labels = {
                  severity = "critical"
                }
                annotations = {
                  summary     = "Pod is crash looping: {{ $labels.namespace }}/{{ $labels.pod }}"
                  description = "Container {{ $labels.container }} restarted {{ $value | humanize }} times in the last 5 minutes"
                }
              },
              {
                alert = "PodNotReady"
                expr  = "kube_pod_status_phase{phase=~\"Failed|Unknown\"} > 0"
                for   = "5m"
                labels = {
                  severity = "warning"
                }
                annotations = {
                  summary     = "Pod stuck in {{ $labels.phase }}: {{ $labels.namespace }}/{{ $labels.pod }}"
                  description = "{{ $labels.pod }} has been in {{ $labels.phase }} phase for over 5 minutes and is not recovering"
                }
              },
              {
                alert = "NodeDiskPressure"
                expr  = "kube_node_status_condition{condition=\"DiskPressure\",status=\"true\"} == 1"
                for   = "0m"
                labels = {
                  severity = "critical"
                }
                annotations = {
                  summary     = "Node {{ $labels.node }} has disk pressure"
                  description = "The node is reporting DiskPressure — it is running low on disk space and new pods may fail to schedule"
                }
              },
            ]
          },
          {
            name = "endpoints"
            rules = [
              {
                alert = "EndpointDown"
                expr  = "probe_success == 0"
                for   = "2m"
                labels = {
                  severity = "critical"
                }
                annotations = {
                  summary     = "Endpoint is down: {{ $labels.instance }}"
                  description = "{{ $labels.instance }} has been failing health checks for over 2 minutes"
                }
              },
              {
                alert = "SlowEndpointResponse"
                expr  = "probe_duration_seconds > 3"
                for   = "5m"
                labels = {
                  severity = "warning"
                }
                annotations = {
                  summary     = "Slow response from {{ $labels.instance }}"
                  description = "Response time is {{ $value | humanizeDuration }} (threshold: 3s) — endpoint has been slow for 5 minutes"
                }
              },
              {
                alert = "SSLCertExpiringSoon"
                expr  = "probe_ssl_earliest_cert_expiry - time() < 86400 * 14"
                for   = "0m"
                labels = {
                  severity = "warning"
                }
                annotations = {
                  summary     = "SSL certificate expiring soon: {{ $labels.instance }}"
                  description = "Certificate for {{ $labels.instance }} expires in {{ $value | humanizeDuration }} — renew before it causes an outage"
                }
              },
            ]
          },
        ]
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
