variable "namespace" {
  description = "Namespace where Nextcloud will be deployed"
  type        = string
  default     = "nextcloud"
}

variable "release_name" {
  description = "Name of the Nextcloud Helm release"
  type        = string
  default     = "nextcloud"
}

variable "cluster_issuer" {
  description = "Cluster issuer for cert-manager TLS"
  type        = string
}

variable "root_domain" {
  description = "Root domain for the Ingress"
  type        = string
}

variable "nextcloud_admin_username" {
  description = "Nextcloud admin username"
  type        = string
  default     = "admin"
}

variable "nextcloud_admin_password" {
  description = "Nextcloud admin password"
  type        = string
  sensitive   = true
}

variable "nextcloud_db_password" {
  description = "PostgreSQL password for Nextcloud"
  type        = string
  sensitive   = true
}

variable "redis_password" {
  description = "Redis password for Nextcloud caching"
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
