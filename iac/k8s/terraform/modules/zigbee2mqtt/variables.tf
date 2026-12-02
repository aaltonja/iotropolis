variable "namespace" {
  description = "Namespace where the Zigbee2MQTT deployment will be created"
  type        = string
  default     = "z2m"
}

variable "release_name" {
  description = "Name of the Zigbee2MQTT release"
  type        = string
  default     = "z2m"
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

variable "cluster_issuer" {
  description = "Cluster issuer for the cert-manager"
  type        = string
}

variable "root_domain" {
  description = "Root domain for the Ingress"
  type        = string
}

variable "gui_auth_token" {
  description = "Auth token for the Zigbee2MQTT GUI"
  type        = string
  sensitive   = true
}

variable "gateway_name" {
  description = "Name of the shared Traefik Gateway"
  type        = string
  default     = "traefik-gateway"
}

variable "gateway_namespace" {
  description = "Namespace of the shared Traefik Gateway"
  type        = string
  default     = "traefik"
}
