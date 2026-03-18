variable "namespace" {
  description = "Namespace where the Cert Manager will be created"
  type        = string
  default     = "cert-manager"
}

variable "release_name" {
  description = "Name of the Cert Manager release"
  type        = string
  default     = "cert-manager"
}

variable "cloudflare_dns_api_token" {
  description = "Cloudflare DNS API token"
  type        = string
}

variable "acme_email" {
  description = "Email address for Let's Encrypt ACME registration"
  type        = string
}