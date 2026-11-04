variable "namespace" {
  description = "Namespace where Prometheus will be deployed"
  type        = string
  default     = "monitoring"
}

variable "release_name" {
  description = "Helm release name for Prometheus"
  type        = string
  default     = "prometheus"
}

variable "retention" {
  description = "Data retention period (e.g. 7d, 30d)"
  type        = string
  default     = "7d"
}

variable "storage_size" {
  description = "PVC size for Prometheus server TSDB"
  type        = string
  default     = "5Gi"
}

variable "blackbox_targets" {
  description = "HTTP(S) endpoints for blackbox-exporter to probe"
  type        = list(string)
  default     = []
}

variable "blackbox_service_url" {
  description = "Internal URL of the blackbox-exporter service"
  type        = string
  default     = ""
}

variable "blackbox_target_modules" {
  description = "Per-URL probe module overrides; endpoints not listed use http_2xx"
  type        = map(string)
  default     = {}
}

variable "blackbox_denial_targets" {
  description = "Public URLs that must return HTTP 403 without a client certificate"
  type        = list(string)
  default     = []
}
