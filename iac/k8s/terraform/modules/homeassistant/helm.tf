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
      # TODO ingress

      configuration = {
        enabled    = true
        force_init = true
        templateConfig = templatefile("${path.module}/configuration.yaml",
          {
            mqtt = {
              broker   = var.mqtt_config.server
              user     = var.mqtt_config.user
              password = var.mqtt_config.password
            }
          }
        )
      }
    }
  )]
}