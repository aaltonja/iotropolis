resource "helm_release" "traefik" {
  name       = var.release_name
  namespace  = var.namespace
  chart      = "traefik"
  repository = "https://traefik.github.io/charts"
  version    = var.chart_version

  timeout         = 600  # 10 minutes; Traefik pulls ~200 MB and waits for LB IP
  cleanup_on_fail = true # remove failed install so retry doesn't hit "name still in use"
  atomic          = true # roll back automatically on failure (implies wait = true)

  depends_on = [
    kubectl_manifest.gateway_api_crds,
    kubernetes_namespace_v1.traefik,
  ]

  values = [
    yamlencode({
      image = {
        tag = var.image_tag
      }

      providers = {
        kubernetesIngress = {
          enabled = false
        }
        kubernetesGateway = {
          enabled = true
        }
      }

      gateway = {
        create          = true
        namespacePolicy = "All"
      }

      ports = {
        web = {
          port        = 8000
          exposedPort = 80
          expose = {
            default = true
          }
          redirections = {
            entryPoint = {
              to     = "websecure"
              scheme = "https"
            }
          }
        }
        websecure = {
          port        = 8443
          exposedPort = 443
          expose = {
            default = true
          }
        }
      }

      service = {
        type = "LoadBalancer"
        spec = {
          externalTrafficPolicy = "Local"
        }
      }
    })
  ]
}
