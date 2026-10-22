# Uptime Kuma: lightweight HTTP/TCP endpoint uptime monitoring with a web UI.
# After deploy, visit https://status.<root_domain> to:
#   1. Create an admin account (first visit)
#   2. Add monitors for: hass, nextcloud, z2m, grafana endpoints
#   3. Configure notification channels (Telegram, email, etc.)

resource "helm_release" "uptime_kuma" {
  name             = var.release_name
  namespace        = kubernetes_namespace_v1.uptime_kuma.metadata[0].name
  create_namespace = false
  repository       = "https://helm.irsigler.cloud"
  chart            = "uptime-kuma"
  version          = "4.1.0"

  values = [yamlencode({
    resources = {
      requests = {
        cpu    = "10m"
        memory = "64Mi"
      }
      limits = {
        cpu    = "100m"
        memory = "128Mi"
      }
    }

    persistence = {
      enabled          = true
      storageClassName = "microk8s-hostpath"
      size             = "1Gi"
    }

    ingress = {
      enabled = true
      annotations = {
        "nginx.ingress.kubernetes.io/ssl-redirect" = "true"
        "cert-manager.io/cluster-issuer"           = var.cluster_issuer
      }
      ingressClassName = "nginx"
      hosts = [
        {
          host = "status.${var.root_domain}"
          paths = [
            {
              path     = "/"
              pathType = "Prefix"
            }
          ]
        }
      ]
      tls = [
        {
          hosts      = ["status.${var.root_domain}"]
          secretName = "uptime-kuma-tls-cert"
        }
      ]
    }
  })]
}
