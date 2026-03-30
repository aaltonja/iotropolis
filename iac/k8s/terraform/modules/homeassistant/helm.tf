resource "helm_release" "hass" {
  name       = var.release_name
  namespace  = var.namespace
  chart      = "home-assistant"
  repository = "http://pajikos.github.io/home-assistant-helm-chart/"
  version    = "0.3.49"

  values = [yamlencode(
    {
      replicaCount = 1
      nameOverride = var.release_name

      service = {
        type = "ClusterIP"
      }

      persistence = {
        enabled      = true
        accessMode   = "ReadWriteOnce"
        size         = "5Gi"
        storageClass = "microk8s-hostpath"
      }

      ingress = {
        enabled = true
        annotations = {
          "nginx.ingress.kubernetes.io/ssl-redirect" = "true"
          "cert-manager.io/cluster-issuer"           = "${var.cluster_issuer}"
        }
        className = "nginx"
        hosts = [
          {
            host = "hass.${var.root_domain}"
            paths = [
              {
                path     = "/"
                pathType = "Prefix"
                backend = {
                  service = {
                    name = "hass"
                    port = {
                      number = 8080
                    }
                  }
                }
              }
            ]
          }
        ],
        tls = [
          {
            hosts      = ["hass.${var.root_domain}"]
            secretName = "hass-tls-cert"
          }
        ]
      }

      configuration = {
        enabled        = true
        force_init     = true
        templateConfig = templatefile("${path.module}/configuration.yaml", {})
      }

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
    }
  )]
}