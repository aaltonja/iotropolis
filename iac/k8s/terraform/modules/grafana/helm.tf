resource "helm_release" "grafana" {
  name = var.release_name
  namespace = var.namespace
  create_namespace = var.namespace == "grafana" ? true : false
  repository       = "https://grafana.github.io/helm-charts"
  chart            = "grafana"
  version          = "8.8.2"
}