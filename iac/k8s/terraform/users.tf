locals {
  mosquitto_users = {
    "z2m" = {
      name     = "z2m"
      password = var.z2m_mqtt_password
    },
    hass = {
      name     = "hass"
      password = var.homeassistant_mqtt_password
    }
  }
}
