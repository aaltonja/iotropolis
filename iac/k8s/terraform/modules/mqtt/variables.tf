variable "namespace" {
  description = "Namespace where the Mosquitto deployment will be created"
  type        = string
  default     = "mqtt"
}

variable "release_name" {
  description = "Name of the Mosquitto release"
  type        = string
  default     = "mosquitto"
}

variable "replicas" {
  description = "Number of replicas for the Mosquitto deployment"
  type        = number
  default     = 1
}

variable "image_tag" {
  description = "Tag of the Eclipse Mosquitto Docker image"
  type        = string
  default     = "2.0"
}

variable "mqtt_port" {
  description = "Port for the MQTT protocol"
  type        = number
  default     = 1883
}

variable "websocket_port" {
  description = "Port for the MQTT over Websockets protocol"
  type        = number
  default     = 9001
}

variable "mosquitto_user_grants" {
  description = "List of Mosquitto users with their passwords and permissions"
  type = list(object({
    username = string
    password = string
    grants = list(object({
      type  = string
      topic = string
    }))
  }))
}