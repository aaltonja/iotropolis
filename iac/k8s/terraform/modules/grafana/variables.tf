variable "namespace" {
  description = "Namespace to deploy Grafana"
  type        = string
  default     = "grafana"
}

variable "release_name" {
  description = "Name of the Grafana release"
  type        = string
  default     = "grafana"
}

variable "admin_password" {
  description = "Grafana admin panel password"
  type        = string
  sensitive   = true
}

variable "prometheus_url" {
  description = "Internal URL of the Prometheus server (from prometheus module output)"
  type        = string
}

variable "loki_url" {
  description = "Internal URL of the Loki server (from loki module output)"
  type        = string
}

variable "root_domain" {
  description = "Root domain for the Ingress (e.g. iotropolis.fi)"
  type        = string
}

variable "cluster_issuer" {
  description = "Cluster issuer name for cert-manager TLS"
  type        = string
}

variable "telegram_bot_token" {
  description = "Telegram bot token for alert notifications"
  type        = string
  sensitive   = true
}

variable "telegram_chat_id" {
  description = "Telegram chat ID to send alerts to"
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
