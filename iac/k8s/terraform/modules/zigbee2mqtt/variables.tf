variable "namespace" {
  description = "Namespace where the Zigbee2MQTT deployment will be created"
  type        = string
  default     = "z2m"
}

variable "release_name" {
  description = "Name of the Zigbee2MQTT release"
  type        = string
  default     = "z2m"
}

variable "permit_join" {
  description = "Allow devices to join the Zigbee network"
  type        = bool
  default     = false
}

variable "mqtt_config" {
  description = "MQTT server conf"
  type = object({
    server     = string
    base_topic = string
    user       = string
    password   = string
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

variable "root_domain" {
  description = "Root domain for the Ingress"
  type        = string
}

variable "backup_image_tag" {
  description = "Tag of the backup image"
  type        = string
}

variable "gui_auth_token" {
  description = "Auth token for the Zigbee2MQTT GUI"
  type        = string
  sensitive   = true
}