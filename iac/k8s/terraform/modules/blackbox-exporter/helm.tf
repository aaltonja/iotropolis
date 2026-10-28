# Deploys into the existing monitoring namespace alongside Prometheus.
# No separate namespace needed — keeps monitoring concerns co-located.

locals {
  http_2xx = {
    prober  = "http"
    timeout = "10s"
    http = {
      valid_http_versions   = ["HTTP/1.1", "HTTP/2.0"]
      valid_status_codes    = [] # defaults to 2xx
      follow_redirects      = true
      preferred_ip_protocol = "ip4"
      tls_config = {
        insecure_skip_verify = false
      }
    }
  }
}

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

    podSecurityContext = {
      fsGroup = 1000
    }

    extraSecretMounts = var.mtls_client_secret_name == null ? [] : [{
      name        = "mtls-client"
      mountPath   = "/etc/blackbox-exporter/mtls"
      secretName  = var.mtls_client_secret_name
      readOnly    = true
      defaultMode = 288 # 0440: exporter user/group only
    }]

    config = {
      modules = merge(
        {
          http_2xx = local.http_2xx
          http_403 = merge(local.http_2xx, {
            http = merge(local.http_2xx.http, {
              valid_status_codes = [403]
              follow_redirects   = false
            })
          })
        },
        var.mtls_client_secret_name == null ? {} : {
          http_2xx_mtls = merge(local.http_2xx, {
            http = merge(local.http_2xx.http, {
              tls_config = {
                insecure_skip_verify = false
                cert_file            = "/etc/blackbox-exporter/mtls/tls.crt"
                key_file             = "/etc/blackbox-exporter/mtls/tls.key"
              }
            })
          })
        }
      )
    }
  })]
}
