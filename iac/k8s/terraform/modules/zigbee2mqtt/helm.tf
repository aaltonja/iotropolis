resource "helm_release" "zigbee2mqtt" {
  name       = var.release_name
  namespace  = var.namespace
  chart      = "zigbee2mqtt"
  repository = "https://koenkk.github.io/zigbee2mqtt-chart"
  version    = "2.0.0"

  # Downgrade the image tag to 1.37.1 if getting errors like
  # Error: EROFS: read-only file system, open '/app/data/configuration.yaml'...
  # from 1.37.1 -> there is an issue https://github.com/Koenkk/zigbee2mqtt-chart/issues/4
  # At least 2.0.0 fails immediatly

  values = [yamlencode(
    {
      nameOverride = var.release_name
      image = {
        tag = "1.42.0" # test downgrading to 1.37.1 if 
      }
      ingress = {
        enabled = true
        annotations = {
          "kubernetes.io/ingress.class"                = "nginx"
          "nginx.ingress.kubernetes.io/rewrite-target" = "/"
          "nginx.ingress.kubernetes.io/ssl-redirect"   = "false" # Enforces HTTPS, this is default value
          "cert-manager.io/cluster-issuer"             = "${var.cluster_issuer}"
        }
        ingressClassName = "nginx"
        hosts = [
          {
            host = "z2m.${var.root_domain}"
            paths = [
              {
                path     = "/"
                pathType = "Prefix"
                backend = {
                  service = {
                    name = "z2m"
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
            hosts      = ["z2m.${var.root_domain}"]
            secretName = "z2m-tls-cert"
          }
        ]
      }
      service = {
        type = "ClusterIP"
      }
      statefulset = {
        storage = {
          enabled          = true
          size             = "1Gi"
          storageClassName = "microk8s-hostpath"
        }
      }
      zigbee2mqtt = {
        permit_join = var.permit_join
        mqtt = {
          base_topic = var.mqtt_config.base_topic
          server     = "mqtt://${var.mqtt_config.server}"
          user       = var.mqtt_config.user
          password   = var.mqtt_config.password
        }
        serial = {
          adapter = "ember" # based on USB chipset
          port    = "/dev/ttyUSB0"
        }
        homeassistant = {
          enabled = true
        }
        advanced = {
          log_level = "warning"
        }
        frontend = {
          auth_token = "${var.gui_auth_token}"
        }
      }
      volumeMounts = [
        {
          name      = "usb"
          mountPath = "/dev/ttyUSB0"
        }
      ]
      volumes = [
        {
          name = "usb"
          hostPath = {
            path = "/dev/ttyUSB0"
            type = "CharDevice"
          }
        },
      ]
    }
  )]
}