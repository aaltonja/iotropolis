# ---------------------------------------------------------------------------
# Inline Telegram notification template for the contact point message field.
# Uses HTML formatting (matching parse_mode = "HTML" on the contact point).
#
# Helm's `tpl` function processes ALL alerting values as Go templates, and
# `yamlencode` encodes " as \" in YAML double-quoted strings — making the
# {{ "{{" }} escaping approach fail inside tpl actions.
#
# Fix: use Go raw string literals (backticks) inside template actions.
# Backticks are not special in YAML double-quoted strings, so they survive
# yamlencode intact:
#   {{ `{{` }}  →  tpl outputs {{  →  Grafana sees {{
#   {{ `}}` }}  →  tpl outputs }}  →  Grafana sees }}
# String comparisons also use backtick literals (`resolved`, `critical`)
# for the same reason — no " to escape.
#
# The template is written inline in the message field (no define block and
# no templates.yaml needed).
# ---------------------------------------------------------------------------
locals {
  telegram_message = <<-EOT
    {{ `{{` }}- if eq .Status `resolved` -{{ `}}` }}
    ✅ <b>RESOLVED: {{ `{{` }} .CommonLabels.alertname {{ `}}` }}</b>
    {{ `{{` }}- else if eq .CommonLabels.severity `critical` -{{ `}}` }}
    🚨 <b>CRITICAL: {{ `{{` }} .CommonLabels.alertname {{ `}}` }}</b>
    {{ `{{` }}- else -{{ `}}` }}
    ⚠️ <b>WARNING: {{ `{{` }} .CommonLabels.alertname {{ `}}` }}</b>
    {{ `{{` }}- end }}
    {{ `{{` }} range .Alerts -{{ `}}` }}
    {{ `{{` }}- if .Annotations.summary }}
    📌 {{ `{{` }} .Annotations.summary {{ `}}` }}
    {{ `{{` }} end -{{ `}}` }}
    {{ `{{` }}- if .Annotations.description }}
    ℹ️ {{ `{{` }} .Annotations.description {{ `}}` }}
    {{ `{{` }} end -{{ `}}` }}
    {{ `{{` }}- if .Labels.namespace }}
    📦 Namespace: <code>{{ `{{` }} .Labels.namespace {{ `}}` }}</code>
    {{ `{{` }} end -{{ `}}` }}
    {{ `{{` }}- if .Labels.pod }}
    🐳 Pod: <code>{{ `{{` }} .Labels.pod {{ `}}` }}</code>
    {{ `{{` }} end -{{ `}}` }}
    {{ `{{` }}- if .Labels.node }}
    🖥 Node: <code>{{ `{{` }} .Labels.node {{ `}}` }}</code>
    {{ `{{` }} end -{{ `}}` }}
    {{ `{{` }}- if .Labels.instance }}
    🔗 Target: <code>{{ `{{` }} .Labels.instance {{ `}}` }}</code>
    {{ `{{` }} end -{{ `}}` }}
    {{ `{{` }}- if .Values.B }}
    📊 Count: {{ `{{` }} .Values.B {{ `}}` }}
    {{ `{{` }} end -{{ `}}` }}
    {{ `{{` }}- end -{{ `}}` }}
    <a href='{{ `{{` }} .ExternalURL {{ `}}` }}alerting/list'>▶ View in Grafana</a>
    EOT
}

resource "helm_release" "grafana" {
  name             = var.release_name
  namespace        = kubernetes_namespace_v1.grafana.metadata[0].name
  create_namespace = false
  repository       = "https://grafana-community.github.io/helm-charts"
  chart            = "grafana"
  version          = "12.11.2"

  values = [yamlencode({
    adminPassword = var.admin_password

    # The 24h observed maximum nearly reached 384Mi and the last termination was OOMKilled.
    resources = {
      requests = {
        cpu    = "50m"
        memory = "150Mi"
      }
      limits = {
        cpu    = "200m"
        memory = "512Mi"
      }
    }

    persistence = {
      enabled          = true
      storageClassName = "microk8s-hostpath"
      size             = "1Gi"
    }

    # microk8s-hostpath volumes are owned by root — the chown init container
    # fails without elevated privileges. Disable it and use fsGroup instead,
    # which lets Kubernetes handle volume ownership at mount time.
    initChownData = {
      enabled = false
    }

    securityContext = {
      runAsUser           = 472
      runAsGroup          = 472
      fsGroup             = 472
      fsGroupChangePolicy = "OnRootMismatch"
    }

    # Auto-configure Prometheus and Loki datasources on startup.
    # Fixed UIDs are required so alert rules can reference them deterministically.
    datasources = {
      "datasources.yaml" = {
        apiVersion = 1
        datasources = [
          {
            name      = "Prometheus"
            type      = "prometheus"
            uid       = "prometheus"
            url       = var.prometheus_url
            isDefault = true
            access    = "proxy"
          },
          {
            name   = "Loki"
            type   = "loki"
            uid    = "loki"
            url    = var.loki_url
            access = "proxy"
          }
        ]
      }
    }

    # Dashboard provider — reads JSON files from /var/lib/grafana/dashboards/default
    dashboardProviders = {
      "dashboardproviders.yaml" = {
        apiVersion = 1
        providers = [
          {
            name            = "default"
            orgId           = 1
            folder          = ""
            type            = "file"
            disableDeletion = false
            editable        = true
            options = {
              path = "/var/lib/grafana/dashboards/default"
            }
          }
        ]
      }
    }

    # Dashboards downloaded from grafana.com on startup.
    # Requires outbound internet from the pod.
    dashboards = {
      default = {
        # Hardware metrics — CPU, memory, disk, network per node
        node-exporter-full = {
          gnetId     = 1860
          revision   = 37
          datasource = "Prometheus"
        }
        # Blackbox exporter — endpoint availability and TLS cert status
        blackbox-exporter = {
          gnetId     = 7587
          revision   = 3
          datasource = "Prometheus"
        }
        # Loki log explorer — search and browse logs from all pods
        loki-logs = {
          gnetId     = 13639
          revision   = 2
          datasource = "Loki"
        }
        # cert-manager — certificate issuance status and expiry countdown
        cert-manager = {
          gnetId     = 20842
          revision   = 3
          datasource = "Prometheus"
        }

      }
    }

    ingress = {
      enabled = true
      annotations = {
        "nginx.ingress.kubernetes.io/ssl-redirect" = "true"
        "cert-manager.io/cluster-issuer"           = var.cluster_issuer
      }
      ingressClassName = "nginx"
      hosts            = ["monitoring.${var.root_domain}"]
      tls = [
        {
          hosts      = ["monitoring.${var.root_domain}"]
          secretName = "grafana-tls-cert"
        }
      ]
    }

    # ---------------------------------------------------------------------------
    # Provisioned alert rules — no manual setup in the UI needed.
    # Alerts are visible under Grafana → Alerting → Alert rules.
    # To receive notifications: Grafana → Alerting → Contact points → add one
    # (Telegram, email, Slack, etc.) then edit the default notification policy.
    # ---------------------------------------------------------------------------
    alerting = {
      # Telegram contact point — all alerts route here
      "contactpoints.yaml" = {
        apiVersion = 1
        contactPoints = [
          {
            orgId = 1
            name  = "Telegram"
            receivers = [
              {
                uid  = "telegram"
                type = "telegram"
                settings = {
                  bottoken   = var.telegram_bot_token
                  chatid     = var.telegram_chat_id
                  parse_mode = "HTML"
                  message    = local.telegram_message
                }
                disableResolveMessage = false
              }
            ]
          }
        ]
      }

      # Routing tree:
      #   default  → Telegram, repeat every 4h
      #   critical → Telegram, repeat every 1h (faster re-notification for urgent issues)
      "policies.yaml" = {
        apiVersion = 1
        policies = [
          {
            orgId           = 1
            receiver        = "Telegram"
            group_by        = ["alertname", "namespace"]
            group_wait      = "30s"
            group_interval  = "5m"
            repeat_interval = "4h"
            routes = [
              {
                receiver        = "Telegram"
                matchers        = ["severity=critical"]
                repeat_interval = "1h"
              }
            ]
          }
        ]
      }

      "folders.yaml" = {
        apiVersion = 1
        folders = [
          {
            uid   = "log-alerts"
            title = "Log Alerts"
          },
          {
            uid   = "infra-alerts"
            title = "Infrastructure Alerts"
          }
        ]
      }

      "rules.yaml" = {
        apiVersion = 1
        groups = [
          {
            orgId    = 1
            name     = "Log Alerts"
            folder   = "Log Alerts"
            interval = "1m"
            rules = [
              {
                # Fires when any pod emits >5 error/exception/fatal log lines in 5 min.
                # Threshold of 5 avoids noise from benign one-off warnings.
                uid          = "pod-error-logs"
                title        = "Pod Error Logs"
                condition    = "C"
                for          = "5m"
                noDataState  = "OK"
                execErrState = "Error"
                labels = {
                  severity = "warning"
                }
                annotations = {
                  summary     = "Error logs in {{ \"{{\" }} $labels.namespace {{ \"}}\" }}/{{ \"{{\" }} $labels.pod {{ \"}}\" }}"
                  description = "{{ \"{{\" }} $values.B {{ \"}}\" }} error or exception log lines in the last 5 minutes (threshold: 5)"
                }
                data = [
                  {
                    refId             = "A"
                    datasourceUid     = "loki"
                    queryType         = "range"
                    relativeTimeRange = { from = 300, to = 0 }
                    model = {
                      refId     = "A"
                      expr      = "sum by (namespace, pod) (count_over_time({namespace=~\".+\", namespace!~\"grafana|logging|ingress-nginx\"} |~ \"(?i)(error|exception)\" [5m]))"
                      queryType = "range"
                    }
                  },
                  {
                    refId             = "B"
                    datasourceUid     = "__expr__"
                    relativeTimeRange = { from = 300, to = 0 }
                    model = {
                      refId      = "B"
                      type       = "reduce"
                      reducer    = "last"
                      expression = "A"
                    }
                  },
                  {
                    refId             = "C"
                    datasourceUid     = "__expr__"
                    relativeTimeRange = { from = 300, to = 0 }
                    model = {
                      refId      = "C"
                      type       = "threshold"
                      expression = "B"
                      conditions = [
                        {
                          evaluator = { type = "gt", params = [5] }
                          operator  = { type = "and" }
                        }
                      ]
                    }
                  }
                ]
              },
              {
                # Fires immediately on any fatal/panic log line — these indicate crashes.
                uid          = "pod-fatal-logs"
                title        = "Pod Fatal/Panic Logs"
                condition    = "C"
                for          = "0s"
                noDataState  = "OK"
                execErrState = "Error"
                labels = {
                  severity = "critical"
                }
                annotations = {
                  summary     = "Fatal/panic logs in {{ \"{{\" }} $labels.namespace {{ \"}}\" }}/{{ \"{{\" }} $labels.pod {{ \"}}\" }}"
                  description = "{{ \"{{\" }} $values.B {{ \"}}\" }} fatal or panic log line(s) in the last 5 minutes — {{ \"{{\" }} $labels.pod {{ \"}}\" }} may be crashing"
                }
                data = [
                  {
                    refId             = "A"
                    datasourceUid     = "loki"
                    queryType         = "range"
                    relativeTimeRange = { from = 300, to = 0 }
                    model = {
                      refId     = "A"
                      expr      = "sum by (namespace, pod) (count_over_time({namespace=~\".+\", namespace!~\"grafana|logging|ingress-nginx\"} |~ \"(?i)(fatal|panic)\" [5m]))"
                      queryType = "range"
                    }
                  },
                  {
                    refId             = "B"
                    datasourceUid     = "__expr__"
                    relativeTimeRange = { from = 300, to = 0 }
                    model = {
                      refId      = "B"
                      type       = "reduce"
                      reducer    = "last"
                      expression = "A"
                    }
                  },
                  {
                    refId             = "C"
                    datasourceUid     = "__expr__"
                    relativeTimeRange = { from = 300, to = 0 }
                    model = {
                      refId      = "C"
                      type       = "threshold"
                      expression = "B"
                      conditions = [
                        {
                          evaluator = { type = "gt", params = [0] }
                          operator  = { type = "and" }
                        }
                      ]
                    }
                  }
                ]
              }
            ]
          },
          # ---------------------------------------------------------------
          # Infrastructure alert rules — evaluated by Grafana, querying
          # Prometheus datasource. Routes to Telegram via the same contact
          # point and message template as the Loki log alerts above.
          # ---------------------------------------------------------------
          {
            orgId    = 1
            name     = "Infrastructure Alerts"
            folder   = "Infrastructure Alerts"
            interval = "1m"
            rules = [
              {
                uid          = "infra-high-disk"
                title        = "High Disk Usage"
                condition    = "C"
                for          = "5m"
                noDataState  = "NoData"
                execErrState = "Error"
                labels       = { severity = "warning" }
                annotations = {
                  summary     = "Low disk space on {{ \"{{\" }} $labels.instance {{ \"}}\" }}"
                  description = "Root filesystem is {{ \"{{\" }} $values.B.Value | humanizePercentage {{ \"}}\" }} free (threshold: 20%)"
                }
                data = [
                  {
                    refId             = "A"
                    datasourceUid     = "prometheus"
                    queryType         = ""
                    relativeTimeRange = { from = 600, to = 0 }
                    model = {
                      refId   = "A"
                      expr    = "node_filesystem_avail_bytes{mountpoint=\"/\"} / node_filesystem_size_bytes{mountpoint=\"/\"}"
                      instant = true
                      range   = false
                    }
                  },
                  {
                    refId             = "B"
                    datasourceUid     = "__expr__"
                    relativeTimeRange = { from = 600, to = 0 }
                    model = {
                      refId      = "B"
                      type       = "reduce"
                      reducer    = "last"
                      expression = "A"
                    }
                  },
                  {
                    refId             = "C"
                    datasourceUid     = "__expr__"
                    relativeTimeRange = { from = 600, to = 0 }
                    model = {
                      refId      = "C"
                      type       = "threshold"
                      expression = "B"
                      conditions = [{
                        evaluator = { type = "lt", params = [0.20] }
                        operator  = { type = "and" }
                      }]
                    }
                  }
                ]
              },
              {
                uid          = "infra-high-memory"
                title        = "High Memory Usage"
                condition    = "C"
                for          = "10m"
                noDataState  = "NoData"
                execErrState = "Error"
                labels       = { severity = "warning" }
                annotations = {
                  summary     = "High memory usage on {{ \"{{\" }} $labels.instance {{ \"}}\" }}"
                  description = "Memory usage is at {{ \"{{\" }} $values.B.Value | humanizePercentage {{ \"}}\" }} and has been above 85% for over 10 minutes"
                }
                data = [
                  {
                    refId             = "A"
                    datasourceUid     = "prometheus"
                    queryType         = ""
                    relativeTimeRange = { from = 600, to = 0 }
                    model = {
                      refId   = "A"
                      expr    = "1 - (node_memory_MemAvailable_bytes / node_memory_MemTotal_bytes)"
                      instant = true
                      range   = false
                    }
                  },
                  {
                    refId             = "B"
                    datasourceUid     = "__expr__"
                    relativeTimeRange = { from = 600, to = 0 }
                    model = {
                      refId      = "B"
                      type       = "reduce"
                      reducer    = "last"
                      expression = "A"
                    }
                  },
                  {
                    refId             = "C"
                    datasourceUid     = "__expr__"
                    relativeTimeRange = { from = 600, to = 0 }
                    model = {
                      refId      = "C"
                      type       = "threshold"
                      expression = "B"
                      conditions = [{
                        evaluator = { type = "gt", params = [0.85] }
                        operator  = { type = "and" }
                      }]
                    }
                  }
                ]
              },
              {
                uid          = "infra-high-cpu"
                title        = "High CPU Load"
                condition    = "C"
                for          = "15m"
                noDataState  = "NoData"
                execErrState = "Error"
                labels       = { severity = "warning" }
                annotations = {
                  summary     = "High CPU load on {{ \"{{\" }} $labels.instance {{ \"}}\" }}"
                  description = "CPU is only {{ \"{{\" }} $values.B.Value | humanizePercentage {{ \"}}\" }} idle — system has been under heavy load for 15 minutes (threshold: 10% idle)"
                }
                data = [
                  {
                    refId             = "A"
                    datasourceUid     = "prometheus"
                    queryType         = ""
                    relativeTimeRange = { from = 600, to = 0 }
                    model = {
                      refId   = "A"
                      expr    = "avg(rate(node_cpu_seconds_total{mode=\"idle\"}[5m]))"
                      instant = true
                      range   = false
                    }
                  },
                  {
                    refId             = "B"
                    datasourceUid     = "__expr__"
                    relativeTimeRange = { from = 600, to = 0 }
                    model = {
                      refId      = "B"
                      type       = "reduce"
                      reducer    = "last"
                      expression = "A"
                    }
                  },
                  {
                    refId             = "C"
                    datasourceUid     = "__expr__"
                    relativeTimeRange = { from = 600, to = 0 }
                    model = {
                      refId      = "C"
                      type       = "threshold"
                      expression = "B"
                      conditions = [{
                        evaluator = { type = "lt", params = [0.10] }
                        operator  = { type = "and" }
                      }]
                    }
                  }
                ]
              },
              {
                uid          = "infra-pod-crash-looping"
                title        = "Pod Crash Looping"
                condition    = "C"
                for          = "5m"
                noDataState  = "NoData"
                execErrState = "Error"
                labels       = { severity = "critical" }
                annotations = {
                  summary     = "Pod is crash looping: {{ \"{{\" }} $labels.namespace {{ \"}}\" }}/{{ \"{{\" }} $labels.pod {{ \"}}\" }}"
                  description = "Container {{ \"{{\" }} $labels.container {{ \"}}\" }} restarted {{ \"{{\" }} $values.B.Value | humanize {{ \"}}\" }} times in the last 5 minutes"
                }
                data = [
                  {
                    # rate([15m]) needs a wider lookback window
                    refId             = "A"
                    datasourceUid     = "prometheus"
                    queryType         = ""
                    relativeTimeRange = { from = 1200, to = 0 }
                    model = {
                      refId   = "A"
                      expr    = "rate(kube_pod_container_status_restarts_total[15m]) * 60 * 5"
                      instant = true
                      range   = false
                    }
                  },
                  {
                    refId             = "B"
                    datasourceUid     = "__expr__"
                    relativeTimeRange = { from = 1200, to = 0 }
                    model = {
                      refId      = "B"
                      type       = "reduce"
                      reducer    = "last"
                      expression = "A"
                    }
                  },
                  {
                    refId             = "C"
                    datasourceUid     = "__expr__"
                    relativeTimeRange = { from = 1200, to = 0 }
                    model = {
                      refId      = "C"
                      type       = "threshold"
                      expression = "B"
                      conditions = [{
                        evaluator = { type = "gt", params = [0] }
                        operator  = { type = "and" }
                      }]
                    }
                  }
                ]
              },
              {
                uid          = "infra-pod-not-ready"
                title        = "Pod Not Ready"
                condition    = "C"
                for          = "5m"
                noDataState  = "OK"
                execErrState = "Error"
                labels       = { severity = "warning" }
                annotations = {
                  summary     = "Pod stuck in {{ \"{{\" }} $labels.phase {{ \"}}\" }}: {{ \"{{\" }} $labels.namespace {{ \"}}\" }}/{{ \"{{\" }} $labels.pod {{ \"}}\" }}"
                  description = "{{ \"{{\" }} $labels.pod {{ \"}}\" }} has been in {{ \"{{\" }} $labels.phase {{ \"}}\" }} phase for over 5 minutes and is not recovering"
                }
                data = [
                  {
                    refId             = "A"
                    datasourceUid     = "prometheus"
                    queryType         = ""
                    relativeTimeRange = { from = 600, to = 0 }
                    model = {
                      refId   = "A"
                      expr    = "kube_pod_status_phase{phase=~\"Failed|Unknown\"}"
                      instant = true
                      range   = false
                    }
                  },
                  {
                    refId             = "B"
                    datasourceUid     = "__expr__"
                    relativeTimeRange = { from = 600, to = 0 }
                    model = {
                      refId      = "B"
                      type       = "reduce"
                      reducer    = "last"
                      expression = "A"
                    }
                  },
                  {
                    refId             = "C"
                    datasourceUid     = "__expr__"
                    relativeTimeRange = { from = 600, to = 0 }
                    model = {
                      refId      = "C"
                      type       = "threshold"
                      expression = "B"
                      conditions = [{
                        evaluator = { type = "gt", params = [0] }
                        operator  = { type = "and" }
                      }]
                    }
                  }
                ]
              },
              {
                uid          = "infra-node-disk-pressure"
                title        = "Node Disk Pressure"
                condition    = "C"
                for          = "0s"
                noDataState  = "NoData"
                execErrState = "Error"
                labels       = { severity = "critical" }
                annotations = {
                  summary     = "Node {{ \"{{\" }} $labels.node {{ \"}}\" }} has disk pressure"
                  description = "The node is reporting DiskPressure — it is running low on disk space and new pods may fail to schedule"
                }
                data = [
                  {
                    refId             = "A"
                    datasourceUid     = "prometheus"
                    queryType         = ""
                    relativeTimeRange = { from = 600, to = 0 }
                    model = {
                      refId   = "A"
                      expr    = "kube_node_status_condition{condition=\"DiskPressure\",status=\"true\"}"
                      instant = true
                      range   = false
                    }
                  },
                  {
                    refId             = "B"
                    datasourceUid     = "__expr__"
                    relativeTimeRange = { from = 600, to = 0 }
                    model = {
                      refId      = "B"
                      type       = "reduce"
                      reducer    = "last"
                      expression = "A"
                    }
                  },
                  {
                    refId             = "C"
                    datasourceUid     = "__expr__"
                    relativeTimeRange = { from = 600, to = 0 }
                    model = {
                      refId      = "C"
                      type       = "threshold"
                      expression = "B"
                      conditions = [{
                        evaluator = { type = "gt", params = [0] }
                        operator  = { type = "and" }
                      }]
                    }
                  }
                ]
              },
              {
                uid          = "infra-endpoint-down"
                title        = "Endpoint Down"
                condition    = "C"
                for          = "2m"
                noDataState  = "NoData"
                execErrState = "Error"
                labels       = { severity = "critical" }
                annotations = {
                  summary     = "Endpoint is down: {{ \"{{\" }} $labels.instance {{ \"}}\" }}"
                  description = "{{ \"{{\" }} $labels.instance {{ \"}}\" }} has been failing health checks for over 2 minutes"
                }
                data = [
                  {
                    refId             = "A"
                    datasourceUid     = "prometheus"
                    queryType         = ""
                    relativeTimeRange = { from = 600, to = 0 }
                    model = {
                      refId   = "A"
                      expr    = "probe_success{job=\"blackbox-http\"}"
                      instant = true
                      range   = false
                    }
                  },
                  {
                    refId             = "B"
                    datasourceUid     = "__expr__"
                    relativeTimeRange = { from = 600, to = 0 }
                    model = {
                      refId      = "B"
                      type       = "reduce"
                      reducer    = "last"
                      expression = "A"
                    }
                  },
                  {
                    refId             = "C"
                    datasourceUid     = "__expr__"
                    relativeTimeRange = { from = 600, to = 0 }
                    model = {
                      refId      = "C"
                      type       = "threshold"
                      expression = "B"
                      conditions = [{
                        evaluator = { type = "lt", params = [1] }
                        operator  = { type = "and" }
                      }]
                    }
                  }
                ]
              },
              {
                uid          = "infra-mtls-protection"
                title        = "mTLS Protection Check Failed"
                condition    = "C"
                for          = "2m"
                noDataState  = "NoData"
                execErrState = "Error"
                labels       = { severity = "critical" }
                annotations = {
                  summary     = "mTLS protection check failed: {{ \"{{\" }} $labels.instance {{ \"}}\" }}"
                  description = "The certificate-free probe did not receive HTTP 403 for over 2 minutes. Check Cloudflare enforcement and probe connectivity; a 403 from another WAF rule can mask missing mTLS enforcement."
                }
                data = [
                  {
                    refId             = "A"
                    datasourceUid     = "prometheus"
                    queryType         = ""
                    relativeTimeRange = { from = 600, to = 0 }
                    model = {
                      refId   = "A"
                      expr    = "min by (instance) (probe_success{job=\"blackbox-mtls-denial\"} or up{job=\"blackbox-mtls-denial\"})"
                      instant = true
                      range   = false
                    }
                  },
                  {
                    refId             = "B"
                    datasourceUid     = "__expr__"
                    relativeTimeRange = { from = 600, to = 0 }
                    model = {
                      refId      = "B"
                      type       = "reduce"
                      reducer    = "last"
                      expression = "A"
                    }
                  },
                  {
                    refId             = "C"
                    datasourceUid     = "__expr__"
                    relativeTimeRange = { from = 600, to = 0 }
                    model = {
                      refId      = "C"
                      type       = "threshold"
                      expression = "B"
                      conditions = [{
                        evaluator = { type = "lt", params = [1] }
                        operator  = { type = "and" }
                      }]
                    }
                  }
                ]
              },
              {
                uid          = "infra-slow-endpoint"
                title        = "Slow Endpoint Response"
                condition    = "C"
                for          = "5m"
                noDataState  = "NoData"
                execErrState = "Error"
                labels       = { severity = "warning" }
                annotations = {
                  summary     = "Slow response from {{ \"{{\" }} $labels.instance {{ \"}}\" }}"
                  description = "Response time is {{ \"{{\" }} $values.B.Value | humanizeDuration {{ \"}}\" }} (threshold: 5s) — endpoint has been slow for 5 minutes"
                }
                data = [
                  {
                    refId             = "A"
                    datasourceUid     = "prometheus"
                    queryType         = ""
                    relativeTimeRange = { from = 600, to = 0 }
                    model = {
                      refId   = "A"
                      expr    = "probe_duration_seconds{job=\"blackbox-http\"}"
                      instant = true
                      range   = false
                    }
                  },
                  {
                    refId             = "B"
                    datasourceUid     = "__expr__"
                    relativeTimeRange = { from = 600, to = 0 }
                    model = {
                      refId      = "B"
                      type       = "reduce"
                      reducer    = "last"
                      expression = "A"
                    }
                  },
                  {
                    refId             = "C"
                    datasourceUid     = "__expr__"
                    relativeTimeRange = { from = 600, to = 0 }
                    model = {
                      refId      = "C"
                      type       = "threshold"
                      expression = "B"
                      conditions = [{
                        evaluator = { type = "gt", params = [5] }
                        operator  = { type = "and" }
                      }]
                    }
                  }
                ]
              },
              {
                uid          = "infra-ssl-expiring"
                title        = "SSL Certificate Expiring Soon"
                condition    = "C"
                for          = "0s"
                noDataState  = "NoData"
                execErrState = "Error"
                labels       = { severity = "warning" }
                annotations = {
                  summary     = "SSL certificate expiring soon: {{ \"{{\" }} $labels.instance {{ \"}}\" }}"
                  description = "Certificate for {{ \"{{\" }} $labels.instance {{ \"}}\" }} expires in {{ \"{{\" }} $values.B.Value | humanizeDuration {{ \"}}\" }} — renew before it causes an outage"
                }
                data = [
                  {
                    refId             = "A"
                    datasourceUid     = "prometheus"
                    queryType         = ""
                    relativeTimeRange = { from = 600, to = 0 }
                    model = {
                      refId   = "A"
                      expr    = "probe_ssl_earliest_cert_expiry{job=\"blackbox-http\"} - time()"
                      instant = true
                      range   = false
                    }
                  },
                  {
                    refId             = "B"
                    datasourceUid     = "__expr__"
                    relativeTimeRange = { from = 600, to = 0 }
                    model = {
                      refId      = "B"
                      type       = "reduce"
                      reducer    = "last"
                      expression = "A"
                    }
                  },
                  {
                    refId             = "C"
                    datasourceUid     = "__expr__"
                    relativeTimeRange = { from = 600, to = 0 }
                    model = {
                      refId      = "C"
                      type       = "threshold"
                      expression = "B"
                      conditions = [{
                        # 14 days in seconds
                        evaluator = { type = "lt", params = [1209600] }
                        operator  = { type = "and" }
                      }]
                    }
                  }
                ]
              },
              {
                # Fires when a PVC has less than 15% space remaining.
                # Covers Grafana, Home Assistant, Nextcloud, Zigbee2MQTT volumes.
                uid          = "infra-pvc-low-space"
                title        = "PVC Low Space"
                condition    = "C"
                for          = "5m"
                noDataState  = "OK"
                execErrState = "Error"
                labels       = { severity = "warning" }
                annotations = {
                  summary = "PVC running low: {{ \"{{\" }} $labels.persistentvolumeclaim {{ \"}}\" }}"
                  # $values.B.Value can be nil when a series has no data in the window;
                  # use $values.B (string form) which is nil-safe and won't crash humanizePercentage.
                  description = "{{ \"{{\" }} $values.B {{ \"}}\" }} free on PVC {{ \"{{\" }} $labels.persistentvolumeclaim {{ \"}}\" }} in namespace {{ \"{{\" }} $labels.namespace {{ \"}}\" }}"
                }
                data = [
                  {
                    refId             = "A"
                    datasourceUid     = "prometheus"
                    queryType         = ""
                    relativeTimeRange = { from = 600, to = 0 }
                    model = {
                      refId   = "A"
                      expr    = "kubelet_volume_stats_available_bytes / kubelet_volume_stats_capacity_bytes"
                      instant = true
                      range   = false
                    }
                  },
                  {
                    refId             = "B"
                    datasourceUid     = "__expr__"
                    relativeTimeRange = { from = 600, to = 0 }
                    model = {
                      refId      = "B"
                      type       = "reduce"
                      reducer    = "last"
                      expression = "A"
                    }
                  },
                  {
                    refId             = "C"
                    datasourceUid     = "__expr__"
                    relativeTimeRange = { from = 600, to = 0 }
                    model = {
                      refId      = "C"
                      type       = "threshold"
                      expression = "B"
                      conditions = [{
                        evaluator = { type = "lt", params = [0.15] }
                        operator  = { type = "and" }
                      }]
                    }
                  }
                ]
              },
              {
                # Node is reporting MemoryPressure — workloads may be evicted.
                uid          = "infra-node-memory-pressure"
                title        = "Node Memory Pressure"
                condition    = "C"
                for          = "0s"
                noDataState  = "NoData"
                execErrState = "Error"
                labels       = { severity = "critical" }
                annotations = {
                  summary     = "Node {{ \"{{\" }} $labels.node {{ \"}}\" }} has memory pressure"
                  description = "The node is reporting MemoryPressure — it is running low on memory and workloads may be evicted"
                }
                data = [
                  {
                    refId             = "A"
                    datasourceUid     = "prometheus"
                    queryType         = ""
                    relativeTimeRange = { from = 600, to = 0 }
                    model = {
                      refId   = "A"
                      expr    = "kube_node_status_condition{condition=\"MemoryPressure\",status=\"true\"}"
                      instant = true
                      range   = false
                    }
                  },
                  {
                    refId             = "B"
                    datasourceUid     = "__expr__"
                    relativeTimeRange = { from = 600, to = 0 }
                    model = {
                      refId      = "B"
                      type       = "reduce"
                      reducer    = "last"
                      expression = "A"
                    }
                  },
                  {
                    refId             = "C"
                    datasourceUid     = "__expr__"
                    relativeTimeRange = { from = 600, to = 0 }
                    model = {
                      refId      = "C"
                      type       = "threshold"
                      expression = "B"
                      conditions = [{
                        evaluator = { type = "gt", params = [0] }
                        operator  = { type = "and" }
                      }]
                    }
                  }
                ]
              },
              {
                # Covers full node failure (distinct from individual pod-not-ready).
                # 2m grace period avoids noise during rolling restarts.
                uid          = "infra-node-not-ready"
                title        = "Node Not Ready"
                condition    = "C"
                for          = "2m"
                noDataState  = "OK"
                execErrState = "Error"
                labels       = { severity = "critical" }
                annotations = {
                  summary     = "Node {{ \"{{\" }} $labels.node {{ \"}}\" }} is not ready"
                  description = "Node {{ \"{{\" }} $labels.node {{ \"}}\" }} has been in NotReady state for over 2 minutes"
                }
                data = [
                  {
                    refId             = "A"
                    datasourceUid     = "prometheus"
                    queryType         = ""
                    relativeTimeRange = { from = 600, to = 0 }
                    model = {
                      refId   = "A"
                      expr    = "kube_node_status_condition{condition=\"Ready\",status=\"true\"} == 0"
                      instant = true
                      range   = false
                    }
                  },
                  {
                    refId             = "B"
                    datasourceUid     = "__expr__"
                    relativeTimeRange = { from = 600, to = 0 }
                    model = {
                      refId      = "B"
                      type       = "reduce"
                      reducer    = "last"
                      expression = "A"
                    }
                  },
                  {
                    refId             = "C"
                    datasourceUid     = "__expr__"
                    relativeTimeRange = { from = 600, to = 0 }
                    model = {
                      refId      = "C"
                      type       = "threshold"
                      expression = "B"
                      conditions = [{
                        evaluator = { type = "gt", params = [0] }
                        operator  = { type = "and" }
                      }]
                    }
                  }
                ]
              }
            ]
          }
        ]
      }
    }

    "grafana.ini" = {
      server = {
        # Required so that alert notification links point to the Cloudflare tunnel
        # URL instead of the internal cluster address (http://grafana:3000).
        root_url = "https://monitoring.${var.root_domain}"
      }
      users = {
        allow_sign_up = false
      }
      "auth.anonymous" = {
        enabled = false
      }
      # Disable phone-home telemetry and update checks — good practice for
      # self-hosted instances that should not reach out to grafana.com.
      analytics = {
        reporting_enabled = false
        check_for_updates = false
      }
      # Disable the external snapshot service (snapshots.raintank.io).
      # Snapshots should stay within the self-hosted environment.
      snapshots = {
        external_enabled = false
      }
    }
  })]
}