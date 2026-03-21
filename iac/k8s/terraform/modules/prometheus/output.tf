output "server_url" {
  description = "Internal HTTP URL of the Prometheus server (for use as Grafana datasource)"
  value       = "http://${var.release_name}-server.${var.namespace}.svc.cluster.local"
}
