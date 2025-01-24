variable "namespace" {
  description = "Namespace where the Metal LB will be created"
  type        = string
  default     = "metallb"
}

variable "release_name" {
  description = "Name of the Metal LB release"
  type        = string
  default     = "metallb"
}

variable "reserved_ip" {
  description = "Reserved IP address for Metal LB"
  type        = string
  default     = "192.168.1.129"
}