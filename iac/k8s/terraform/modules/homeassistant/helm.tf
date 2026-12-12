resource "helm_release" "hass" {
  name            = var.release_name
  namespace       = var.namespace
  chart           = "home-assistant"
  repository      = "http://pajikos.github.io/home-assistant-helm-chart/"
  version         = "0.3.96"
  timeout         = 600
  cleanup_on_fail = true
  atomic          = true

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
        enabled = false
      }

      configuration = {
        enabled        = true
        templateConfig = templatefile("${path.module}/configuration.yaml", {})
      }

      resources = {
        requests = {
          cpu    = "100m"
          memory = "256Mi"
        }
        limits = {
          cpu    = "500m"
          memory = "768Mi"
        }
      }
    }
  )]
}