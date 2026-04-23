variable "kubeconfig_path" {
  description = "Path to your kubeconfig"
  type        = string
  validation {
    condition     = fileexists(var.kubeconfig_path)
    error_message = "The specified kubeconfig file does not exist."
  }
}

variable "cert_manager_namespace" {
  description = "Namespace where the Cert Manager will be created"
  type        = string
  default     = "cert-manager"
}

variable "cert_manager_release_name" {
  description = "Name of the Cert Manager release"
  type        = string
  default     = "cert-manager"
}

variable "lb_namespace" {
  description = "Namespace where the Metal LB will be created"
  type        = string
  default     = "metallb"
}

variable "lb_release_name" {
  description = "Name of the Metal LB release"
  type        = string
  default     = "metallb"
}

variable "lb_reserved_ip" {
  description = "Reserved IP address for Load Balancer"
  type        = string
  default     = "192.168.1.129"
}

variable "ingress_namespace" {
  description = "Namespace where the NGINX Ingress will be created"
  type        = string
  default     = "ingress-nginx"
}

variable "ingress_release_name" {
  description = "Name of the NGINX Ingress release"
  type        = string
  default     = "ingress-nginx-controller"

}

variable "zigbee_permit_join" {
  description = "Enable devices to join the Zigbee network"
  type        = bool
  default     = false
}

variable "mqtt_namespace" {
  description = "Namespace where the Mosquitto deployment will be created"
  type        = string
  default     = "mqtt"
}

variable "mqtt_release_name" {
  description = "Name of the mqtt release"
  type        = string
  default     = "mosquitto"
}

variable "mqtt_mqtt_port" {
  description = "Port for the MQTT protocol in MQTT deployment"
  type        = number
  default     = 1883

}

variable "grafana_admin_password" {
  description = "Grafana admin panel password"
  type        = string
  sensitive   = true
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

variable "cloudflare_dns_api_token" {
  description = "API token for Cloudflare DNS"
  type        = string
  sensitive   = true
}

variable "acme_email" {
  description = "Email address for Let's Encrypt ACME registration"
  type        = string
}

variable "root_domain" {
  description = "Root domain for the DNS records"
  type        = string
}

variable "backup_image_tag" {
  description = "Tag of the backup image"
  type        = string
  default     = "sha-b1454c8"
}

variable "z2m_gui_auth_token" {
  description = "Auth token for the Zigbee2MQTT GUI"
  type        = string
  sensitive   = true
}

variable "z2m_mqtt_password" {
  description = "Password for the Zigbee2MQTT"
  type        = string
  sensitive   = true
}

variable "homeassistant_mqtt_password" {
  description = "Password for the Home Assistant"
  type        = string
  sensitive   = true
}

variable "nextcloud_admin_password" {
  description = "Nextcloud admin password"
  type        = string
  sensitive   = true
}

variable "nextcloud_db_password" {
  description = "PostgreSQL password for Nextcloud"
  type        = string
  sensitive   = true
}

variable "nextcloud_redis_password" {
  description = "Redis password for Nextcloud caching"
  type        = string
  sensitive   = true
}

variable "telegram_bot_token" {
  description = "Telegram bot token for Grafana alert notifications"
  type        = string
  sensitive   = true
}

variable "telegram_chat_id" {
  description = "Telegram chat ID to send Grafana alerts to"
  type        = string
}
