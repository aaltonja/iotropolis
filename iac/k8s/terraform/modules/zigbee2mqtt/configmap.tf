resource "kubernetes_config_map" "zigbee2mqtt_config" {
  metadata {
    name = "zigbee2mqtt-config"
    namespace = kubernetes_namespace.zigbee2mqtt.metadata.0.name
  }

  data = {
    "configuration.yaml" = yamlencode({
      "permit_join" : true,
      "mqtt" : {
        "base_topic" : "zigbee2mqtt",
        "server" : "mqtt://mqtt:1883",
        "user" : "user",
        "password" : "password"
      },
    })
  }
}