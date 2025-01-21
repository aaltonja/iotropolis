variable "namespace" {
  description = "Namespace where the Home Assistant will be created"
  type        = string
  default     = "hass"
}

variable "release_name" {
  description = "Name of the Home Assistant release"
  type        = string
  default     = "hass"
}

variable "mqtt_config" {
  description = "MQTT server conf"
  type = object({
    server   = string
    user     = string
    password = string
  })
}