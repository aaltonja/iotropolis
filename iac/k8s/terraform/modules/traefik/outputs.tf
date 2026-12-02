output "gateway_name" {
  value       = "traefik-gateway"
  description = "Name of the shared Traefik Gateway resource"
}

output "gateway_namespace" {
  value       = var.namespace
  description = "Namespace of the shared Traefik Gateway resource"
}
