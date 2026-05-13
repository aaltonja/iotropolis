# Deploys into the existing monitoring namespace alongside Prometheus.
# No separate namespace needed — keeps monitoring concerns co-located.

resource "helm_release" "blackbox_exporter" {
  name             = var.release_name
  namespace        = var.namespace
  create_namespace = false
  repository       = "https://prometheus-community.github.io/helm-charts"
  chart            = "prometheus-blackbox-exporter"
  version          = "11.10.0"

  values = [yamlencode({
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

    # HTTP 2xx probe module — follows redirects, verifies TLS
    config = {
      modules = {
        http_2xx = {
          prober  = "http"
          timeout = "10s"
          http = {
            valid_http_versions  = ["HTTP/1.1", "HTTP/2.0"]
            valid_status_codes   = []  # defaults to 2xx
            follow_redirects     = true
            preferred_ip_protocol = "ip4"
            tls_config = {
              insecure_skip_verify = false
            }
          }
        }
      }
    }
  })]
}
