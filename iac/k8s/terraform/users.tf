locals {
  mosquitto_users = {
    "zigbee2mqtt" = {
      name     = "zigbee2mqtt"
      password = "zigbee2mqtt"
      grants = [
        {
          type  = "readwrite"
          topic = "zigbee2mqtt/#"
        },
      ]
    }
  }
}
