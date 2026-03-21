variable "namespace" {
  description = "Namespace where blackbox-exporter will be deployed"
  type        = string
  default     = "monitoring"
}

variable "release_name" {
  description = "Helm release name"
  type        = string
  default     = "blackbox-exporter"
}

variable "targets" {
  description = "List of HTTP(S) URLs to probe"
  type        = list(string)
}
