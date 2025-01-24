variable "namespace" {
  description = "Namespace where the NGINX Ingress will be created"
  type        = string
  default     = "ingress-nginx"
}

variable "release_name" {
  description = "Name of the NGINX Ingress release"
  type        = string
  default     = "ingress-nginx"
}