resource "helm_release" "zigbee2mqtt" {
  name       = var.release_name
  namespace  = kubernetes_namespace.zigbee2mqtt.metadata.0.name
  chart      = "zigbee2mqtt"
  repository = "https://koenkk.github.io/zigbee2mqtt-chart"
  version    = "2.0.0"

  values = [yamlencode(
    {
      image = {
        tag = "1.42.0"
      }
      mqtt = {
        base_topic = "zigbee2mqtt"
        server     = "mqtt://mosquitto.mosquitto.svc.cluster.local:1883"
      }
      statefulset = {
        storage = {
          enabled          = true
          size             = "1Gi"
          storageClassName = "microk8s-hostpath"
        }
      }
      serial = {
        port = "/dev/ttyUSB0" # Update this to the USB path for your Zigbee dongle
      }
      zigbee2mqtt = {
        homeassistant = {
          enabled = false
        }
      }
    }
  )]
}