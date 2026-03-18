resource "helm_release" "nextcloud" {
  name       = var.release_name
  namespace  = var.namespace
  chart      = "nextcloud"
  repository = "https://nextcloud.github.io/helm/"
  version    = "6.6.10" # app version 30.0.6 — verify at https://github.com/nextcloud/helm/releases

  values = [yamlencode({
    image = {
      repository = "nextcloud"
      tag        = "30.0.6"
      pullPolicy = "IfNotPresent"
    }

    replicaCount = 1

    nextcloud = {
      host        = "nextcloud.${var.root_domain}"
      username    = ""
      password    = ""
      tableprefix = "oc_"
      datadir     = "/var/www/html/data"

      existingSecret = {
        enabled     = true
        secretName  = kubernetes_secret_v1.nextcloud_credentials.metadata.0.name
        usernameKey = "nextcloud-username"
        passwordKey = "nextcloud-password"
      }

      redis = {
        enabled                   = true
        existingSecret            = kubernetes_secret_v1.redis_credentials.metadata.0.name
        existingSecretPasswordKey = "redis-password"
      }
    }

    ingress = {
      enabled   = true
      className = "nginx"
      annotations = {
        "cert-manager.io/cluster-issuer"             = var.cluster_issuer
        "nginx.ingress.kubernetes.io/proxy-body-size" = "0"
        "nginx.ingress.kubernetes.io/ssl-redirect"   = "true"
      }
      hosts = [
        {
          host = "nextcloud.${var.root_domain}"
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
          secretName = "nextcloud-tls"
          hosts      = ["nextcloud.${var.root_domain}"]
        }
      ]
    }

    persistence = {
      enabled      = true
      storageClass = "microk8s-hostpath"
      accessMode   = "ReadWriteOnce"
      size         = "20Gi"
    }

    resources = {
      requests = {
        cpu    = "500m"
        memory = "1Gi"
      }
      limits = {
        cpu    = "1500m"
        memory = "2Gi"
      }
    }

    postgresql = {
      enabled = true
      image = {
        repository = "postgres"
        tag        = "15"
        pullPolicy = "IfNotPresent"
      }
      auth = {
        username       = "nextcloud"
        database       = "nextcloud"
        existingSecret = kubernetes_secret_v1.nextcloud_db_credentials.metadata.0.name
      }
      primary = {
        resources = {
          requests = {
            cpu    = "100m"
            memory = "128Mi"
          }
          limits = {
            cpu    = "500m"
            memory = "512Mi"
          }
        }
        persistence = {
          enabled      = true
          storageClass = "microk8s-hostpath"
          size         = "5Gi"
        }
      }
    }

    redis = {
      enabled      = true
      architecture = "standalone"
      auth = {
        enabled                   = true
        existingSecret            = kubernetes_secret_v1.redis_credentials.metadata.0.name
        existingSecretPasswordKey = "redis-password"
      }
      master = {
        resources = {
          requests = {
            cpu    = "50m"
            memory = "32Mi"
          }
          limits = {
            cpu    = "200m"
            memory = "128Mi"
          }
        }
        persistence = {
          enabled      = true
          storageClass = "microk8s-hostpath"
          size         = "1Gi"
        }
      }
    }

    nodeSelector = {
      "kubernetes.io/arch" = "arm64"
    }
  })]

  depends_on = [
    kubernetes_secret_v1.nextcloud_credentials,
    kubernetes_secret_v1.nextcloud_db_credentials,
    kubernetes_secret_v1.redis_credentials,
  ]
}
