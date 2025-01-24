resource "helm_release" "hass" {
  name       = var.release_name
  namespace  = var.namespace
  chart      = "home-assistant"
  repository = "http://pajikos.github.io/home-assistant-helm-chart/"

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
          "kubernetes.io/ingress.class"                = "nginx"
          "nginx.ingress.kubernetes.io/rewrite-target" = "/"
          "nginx.ingress.kubernetes.io/ssl-redirect"   = "true"                  # Enforces HTTPS, this is default value
          "cert-manager.io/cluster-issuer"             = "${var.cluster_issuer}" # Links to selg-signed issuer TODO use reference via variable
        }
        className = "nginx"
        hosts = [
          {
            host = "homeassistant.local"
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
            hosts      = ["homeassistant.local"]
            secretName = "hass-tls-cert" # Secret to store the generated TLS certificate
          }
        ]
      }

      configuration = {
        enabled        = true
        force_init     = true
        templateConfig = templatefile("${path.module}/configuration.yaml", {})
      }
    }
  )]
}