variable "namespace" {
  description = "Namespace where Loki and Promtail will be deployed"
  type        = string
  default     = "logging"
}

variable "loki_release_name" {
  description = "Helm release name for Loki"
  type        = string
  default     = "loki"
}

variable "promtail_release_name" {
  description = "Helm release name for Promtail"
  type        = string
  default     = "promtail"
}

variable "retention" {
  description = "Log retention period in hours (e.g. 168h = 7 days)"
  type        = string
  default     = "168h"
}

variable "storage_size" {
  description = "PVC size for Loki log storage"
  type        = string
  default     = "5Gi"
}
