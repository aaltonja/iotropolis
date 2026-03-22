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
    {{ `{{` }}- if .ValueString }}
    📊 {{ `{{` }} .ValueString {{ `}}` }}
    {{ `{{` }} end -{{ `}}` }}
    {{ `{{` }}- end -{{ `}}` }}
    <a href='{{ `{{` }} .ExternalURL {{ `}}` }}/alerting/list'>▶ View in Grafana</a>
    EOT
}

resource "helm_release" "grafana" {
  name             = var.release_name
  namespace        = kubernetes_namespace.grafana.metadata[0].name
  create_namespace = false
  repository       = "https://grafana-community.github.io/helm-charts"
  chart            = "grafana"
  version          = "11.3.3"

  values = [yamlencode({
    adminPassword = var.admin_password

    resources = {
      requests = {
        cpu    = "50m"
        memory = "128Mi"
      }
      limits = {
        cpu    = "200m"
        memory = "256Mi"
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
      runAsUser    = 472
      runAsGroup   = 472
      fsGroup      = 472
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
    # Popular IDs: 1860 = Node Exporter Full, 6417 = Kubernetes Cluster Overview
    dashboards = {
      default = {
        node-exporter-full = {
          gnetId     = 1860
          revision   = 37
          datasource = "Prometheus"
        }
        kubernetes-cluster = {
          gnetId     = 315
          revision   = 3
          datasource = "Prometheus"
        }
        blackbox-exporter = {
          gnetId     = 7587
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

      # Route all alerts to Telegram, grouped by alertname+namespace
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
          }
        ]
      }

      "folders.yaml" = {
        apiVersion = 1
        folders = [
          {
            uid   = "log-alerts"
            title = "Log Alerts"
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
                uid       = "pod-error-logs"
                title     = "Pod Error Logs"
                condition = "C"
                for       = "5m"
                noDataState  = "NoData"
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
                    refId         = "A"
                    datasourceUid = "loki"
                    queryType     = "range"
                    relativeTimeRange = { from = 300, to = 0 }
                    model = {
                      refId     = "A"
                      expr      = "sum by (namespace, pod) (count_over_time({namespace=~\".+\"} |~ \"(?i)(error|exception)\" [5m]))"
                      queryType = "range"
                    }
                  },
                  {
                    refId         = "B"
                    datasourceUid = "__expr__"
                    relativeTimeRange = { from = 300, to = 0 }
                    model = {
                      refId      = "B"
                      type       = "reduce"
                      reducer    = "last"
                      expression = "A"
                    }
                  },
                  {
                    refId         = "C"
                    datasourceUid = "__expr__"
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
                uid       = "pod-fatal-logs"
                title     = "Pod Fatal/Panic Logs"
                condition = "C"
                for       = "0s"
                noDataState  = "NoData"
                execErrState = "Error"
                labels = {
                  severity = "critical"
                }
                annotations = {
                  summary     = "Fatal/panic logs in {{ \"{{\" }} $labels.namespace {{ \"}}\" }}/{{ \"{{\" }} $labels.pod {{ \"}}\" }}"
                  description = "A fatal or panic log line was detected — {{ \"{{\" }} $labels.pod {{ \"}}\" }} may be crashing"
                }
                data = [
                  {
                    refId         = "A"
                    datasourceUid = "loki"
                    queryType     = "range"
                    relativeTimeRange = { from = 300, to = 0 }
                    model = {
                      refId     = "A"
                      expr      = "sum by (namespace, pod) (count_over_time({namespace=~\".+\"} |~ \"(?i)(fatal|panic)\" [5m]))"
                      queryType = "range"
                    }
                  },
                  {
                    refId         = "B"
                    datasourceUid = "__expr__"
                    relativeTimeRange = { from = 300, to = 0 }
                    model = {
                      refId      = "B"
                      type       = "reduce"
                      reducer    = "last"
                      expression = "A"
                    }
                  },
                  {
                    refId         = "C"
                    datasourceUid = "__expr__"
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
    }
  })]
}