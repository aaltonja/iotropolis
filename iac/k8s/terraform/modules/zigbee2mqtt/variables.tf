variable "namespace" {
  description = "Namespace where the Zigbee2MQTT deployment will be created"
  type        = string
  default     = "zigbee2mqtt"
}

variable "release_name" {
  description = "Name of the Zigbee2MQTT release"
  type        = string
  default     = "zigbee2mqtt"
}

variable "permit_join" {
  description = "Allow devices to join the Zigbee network"
  type        = bool
  default     = false
}

variable "mqtt_config" {
  description = "MQTT server conf"
  type = object({
    server     = string
    base_topic = string
    user       = string
    password   = string
  })
}