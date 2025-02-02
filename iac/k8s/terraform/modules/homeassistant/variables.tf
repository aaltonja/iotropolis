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

variable "root_domain" {
  description = "Root domain for the Ingress"
  type        = string
}

variable "backup_image_tag" {
  description = "Tag of the backup image"
  type        = string
}