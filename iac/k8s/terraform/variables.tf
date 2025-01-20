variable "kubeconfig_path" {
  description = "Path to your kubeconfig"
  type        = string
  default     = "~/.kube/config"
  validation {
    condition     = fileexists(var.kubeconfig_path)
    error_message = "The specified kubeconfig file does not exist."
  }
}

variable "zigbee_permit_join" {
  description = "Enable devices to join the Zigbee network"
  type        = bool
  default     = false
}

variable "mqtt_namespace" {
  description = "Namespace where the Mosquitto deployment will be created"
  type        = string
  default     = "mqtt"
}

variable "mqtt_release_name" {
  description = "Name of the mqtt release"
  type        = string
  default     = "mosquitto"
}

variable "mqtt_mqtt_port" {
  description = "Port for the MQTT protocol in MQTT deployment"
  type        = number
  default     = 1883

}

variable "grafana_replicas" {
  description = "Number of replicas for Grafana deployment"
  type        = number
  default     = 1
}