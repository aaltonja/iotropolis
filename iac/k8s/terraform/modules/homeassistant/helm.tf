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
          "nginx.ingress.kubernetes.io/ssl-redirect"   = "false" # Enforces HTTPS, this is default value
          "cert-manager.io/cluster-issuer"             = "${var.cluster_issuer}"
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
    }
  )]
}