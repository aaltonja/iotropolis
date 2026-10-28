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

variable "mtls_client_secret_name" {
  description = "Existing Secret in the exporter namespace with tls.crt and tls.key for the http_2xx_mtls probe; null disables it"
  type        = string
  default     = null
}
