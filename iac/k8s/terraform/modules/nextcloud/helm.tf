resource "helm_release" "nextcloud" {
  name       = var.release_name
  namespace  = var.namespace
  chart      = "nextcloud"
  repository = "https://nextcloud.github.io/helm/"
  version    = "9.4.1" # chart defaults to app 35.0.2; image below remains pinned separately
  timeout    = 1200

  values = [yamlencode({
    image = {
      repository = "nextcloud"
      tag        = "34.0.5-apache@sha256:b2255a301d94e004f1af0370e5f1256ffb4ee156b231ac4e76aadd6c0e5b44a4"
      pullPolicy = "IfNotPresent"
    }

    replicaCount = 1

    # Major upgrades migrate persisted files/database before Apache starts.
    startupProbe = {
      enabled             = true
      initialDelaySeconds = 30
      periodSeconds       = 10
      timeoutSeconds      = 10
      failureThreshold    = 90
    }

    rbac = {
      enabled = true
      serviceaccount = {
        create = false
        name   = kubernetes_service_account_v1.nextcloud.metadata[0].name
      }
    }

    nextcloud = {
      host        = "nextcloud.${var.root_domain}"
      username    = var.nextcloud_admin_username
      password    = var.nextcloud_admin_password
      tableprefix = "oc_"
      datadir     = "/var/www/html/data"

      configs = {
        "proxy.config.php" = <<-EOF
          <?php
          $CONFIG = [
            'trusted_proxies' => ['10.0.0.0/8'],
            'overwriteprotocol' => 'https',
            'overwrite.cli.url' => 'https://nextcloud.${var.root_domain}',
            'forwarded_for_headers' => ['HTTP_X_FORWARDED_FOR'],
          ];
          EOF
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
        "cert-manager.io/cluster-issuer"              = var.cluster_issuer
        "nginx.ingress.kubernetes.io/proxy-body-size" = "0"
        "nginx.ingress.kubernetes.io/ssl-redirect"    = "true"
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

    internalDatabase = {
      enabled = false # Must be false to use externalDatabase instead of SQLite
    }

    postgresql = {
      enabled = false # Using externalDatabase instead to avoid Bitnami image dependency
    }

    externalDatabase = {
      enabled  = true
      type     = "postgresql"
      host     = "nextcloud-db.nextcloud.svc.cluster.local"
      port     = 5432
      user     = "nextcloud"
      database = "nextcloud"
      password = var.nextcloud_db_password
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

    # Default timeout (5s) is too tight for PHP on a Pi — background cron jobs
    # and garbage collection can make /status.php slow enough to fail the probe,
    # causing unnecessary restarts. Raising timeout to 10s and failureThreshold
    # to 5 gives ~50s grace before the kubelet intervenes.
    livenessProbe = {
      httpGet = {
        path = "/status.php"
        port = 80
      }
      initialDelaySeconds = 10
      periodSeconds       = 10
      timeoutSeconds      = 10
      failureThreshold    = 5
    }
    readinessProbe = {
      httpGet = {
        path = "/status.php"
        port = 80
      }
      initialDelaySeconds = 10
      periodSeconds       = 10
      timeoutSeconds      = 10
      failureThreshold    = 5
    }
  })]

  depends_on = [
    kubernetes_secret_v1.nextcloud_credentials,
    kubernetes_secret_v1.nextcloud_db_credentials,
    kubernetes_secret_v1.redis_credentials,
    kubernetes_stateful_set_v1.nextcloud_db,
    kubernetes_service_v1.nextcloud_db,
  ]
}
