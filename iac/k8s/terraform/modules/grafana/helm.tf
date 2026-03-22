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
                  summary     = "Pod Error Logs"
                  description = "More than 5 error/exception log lines detected in the last 5 minutes"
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
                  summary     = "Pod Fatal/Panic Logs"
                  description = "A fatal or panic log line was detected - pod may be crashing"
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
      users = {
        allow_sign_up = false
      }
      "auth.anonymous" = {
        enabled = false
      }
    }
  })]
}