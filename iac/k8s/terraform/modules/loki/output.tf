output "loki_url" {
  description = "Internal HTTP URL of Loki (for use as Grafana datasource)"
  value       = "http://${var.loki_release_name}.${var.namespace}.svc.cluster.local:3100"
}
