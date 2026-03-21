output "service_url" {
  description = "Internal URL of the blackbox-exporter service"
  value       = "http://${var.release_name}.${var.namespace}.svc.cluster.local:9115"
}
