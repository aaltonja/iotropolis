variable "namespace" {
  description = "Namespace where Traefik will be created"
  type        = string
  default     = "traefik"
}

variable "release_name" {
  description = "Name of the Traefik Helm release"
  type        = string
  default     = "traefik"
}

variable "cluster_issuer" {
  description = "Cert-manager ClusterIssuer to use for TLS certificates"
  type        = string
}

variable "root_domain" {
  description = "Root domain used for Traefik ingress routes"
  type        = string
}

variable "chart_version" {
  description = "Version of the Traefik Helm chart"
  type        = string
  default     = "34.4.1"
}

variable "image_tag" {
  description = "Traefik container image tag"
  type        = string
  default     = "v3.4.1"
}
