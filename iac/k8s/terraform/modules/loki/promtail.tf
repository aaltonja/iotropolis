# Promtail: DaemonSet agent that tails /var/log/pods on the host and ships
# every pod's stdout/stderr to Loki, enriched with pod/namespace/container labels.
# No config needed after deploy — it auto-discovers all pods via the Kubernetes API.

resource "helm_release" "promtail" {
  name       = var.promtail_release_name
  namespace  = kubernetes_namespace_v1.logging.metadata[0].name
  repository = "https://grafana.github.io/helm-charts"
  chart      = "promtail"
  version    = "6.17.1"

  depends_on = [helm_release.loki]

  values = [yamlencode({
    config = {
      clients = [
        {
          url = "http://${var.loki_release_name}.${var.namespace}.svc.cluster.local:3100/loki/api/v1/push"
        }
      ]
    }

    resources = {
      requests = {
        cpu    = "50m"
        memory = "128Mi"
      }
      limits = {
        cpu    = "300m"
        memory = "256Mi"
      }
    }
  })]
}
