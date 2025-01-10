variable "namespace" {
  description = "Namespace to deploy Grafana"
  type        = string
  default     = "grafana"
}

variable "replicas" {
  description = "Number of replicas for Grafana deployment"
  type        = number
  default     = 1
}

variable "release_name" {
  description = "Name of the Grafana release"
  type        = string
  default     = "grafana"
}