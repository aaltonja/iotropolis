# Loki in Monolithic mode — the right choice for a single-node homelab.
# Distributed/microservices mode is for multi-node production clusters.
#
# Storage uses local filesystem (microk8s-hostpath PVC).
# No S3, no memcached, no gateway — keeps RAM usage around 100-150MB.

resource "helm_release" "loki" {
  name             = var.loki_release_name
  namespace        = kubernetes_namespace.logging.metadata[0].name
  create_namespace = false
  repository       = "https://grafana-community.github.io/helm-charts"
  chart            = "loki"
  version          = "13.7.0"

  # Loki chart has large default timeouts on first install
  timeout = 600

  values = [yamlencode({
    # "SingleBinary" was renamed to "Monolithic" in chart 12.0.0 (grafana-community/helm-charts).
    # .Values.singleBinary.* keys are unchanged.
    deploymentMode = "Monolithic"

    loki = {
      auth_enabled = false

      commonConfig = {
        replication_factor = 1
      }

      storage = {
        type = "filesystem"
      }

      schemaConfig = {
        configs = [
          {
            from         = "2024-01-01"
            store        = "tsdb"
            object_store = "filesystem"
            schema       = "v13"
            index = {
              prefix = "loki_index_"
              period = "24h"
            }
          }
        ]
      }

      limits_config = {
        retention_period = var.retention
        volume_enabled   = true
      }
    }

    singleBinary = {
      replicas = 1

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
        storageClass     = "microk8s-hostpath"
        size             = var.storage_size
      }
    }

    # Disable distributed-mode components (not needed in SingleBinary)
    backend = { replicas = 0 }
    read    = { replicas = 0 }
    write   = { replicas = 0 }

    # Disable caches — memcached would consume ~200MB extra RAM on the Pi
    chunksCache  = { enabled = false }
    resultsCache = { enabled = false }

    # Disable extras not needed for home use
    gateway = { enabled = false }
    minio   = { enabled = false }
    test    = { enabled = false }

    selfMonitoring = {
      enabled      = false
      grafanaAgent = { installOperator = false }
    }

    lokiCanary = { enabled = false }

    # kiwigrid/k8s-sidecar 2.x uses Python 3.14 which strictly enforces CA cert keyUsage.
    # MicroK8s self-signed CA lacks this extension, causing the rules sidecar to crash.
    # Pin to 1.x (Python 3.12) until MicroK8s rotates its CA or the chart template
    # correctly maps sidecar.rules.skipTlsVerify -> SKIP_TLS_VERIFY env var.
    sidecar = {
      image = {
        tag = "1.30.3"
      }
    }
  })]
}
