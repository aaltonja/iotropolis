resource "helm_release" "zigbee2mqtt" {
  name       = var.release_name
  namespace  = kubernetes_namespace.zigbee2mqtt.metadata.0.name
  chart      = "zigbee2mqtt"
  repository = "https://koenkk.github.io/zigbee2mqtt-chart"
  version    = "2.0.0"

  values = [
    {
      mqtt = {
        base_topic = "zigbee2mqtt"
        server     = "mqtt://mosquitto.mosquitto.svc.cluster.local:1883"
      }
      persistence = {
        enabled     = true
        size        = "1Gi"
        accessModes = ["ReadWriteOnce"]
        #storageClass = "local-path" #TODO
      }
      serial = {
        port = "/dev/ttyUSB0" # Update this to the USB path for your Zigbee dongle
      }
      frontend = {
        enabled = true
      }
      logging = {
        level = "info"
      }
    }
  ]
}