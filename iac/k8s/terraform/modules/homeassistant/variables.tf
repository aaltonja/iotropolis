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

variable "mqtt_config" {
  description = "MQTT server conf"
  type = object({
    server   = string
    user     = string
    password = string
  })
}

variable "cluster_issuer" {
  description = "Cluster issuer for the cert-manager"
  type        = string
}

variable "s3_backup_bucket_base_path" {
  description = "Base path for the S3 backup bucket"
  type        = string
}

variable "s3_backup_bucket_access_key" {
  description = "Access key for the S3 backup bucket"
  type        = string
}

variable "s3_backup_bucket_secret_key" {
  description = "Secret key for the S3 backup bucket"
  type        = string
}