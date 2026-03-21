variable "namespace" {
  description = "Namespace where Uptime Kuma will be deployed"
  type        = string
  default     = "uptime-kuma"
}

variable "release_name" {
  description = "Helm release name for Uptime Kuma"
  type        = string
  default     = "uptime-kuma"
}

variable "root_domain" {
  description = "Root domain for the Ingress (e.g. iotropolis.fi)"
  type        = string
}

variable "cluster_issuer" {
  description = "Cluster issuer name for cert-manager TLS"
  type        = string
}
