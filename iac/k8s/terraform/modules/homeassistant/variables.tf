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

variable "cluster_issuer" {
  description = "Cluster issuer for the cert-manager"
  type        = string
}

variable "root_domain" {
  description = "Root domain for the Ingress"
  type        = string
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
