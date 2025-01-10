provider "kubernetes" {
  config_path = var.kubeconfig_path
}

provider "helm" {
  kubernetes {
    config_path = var.kubeconfig_path
  }
}

module "grafana" {
  source = "./modules/grafana"

  namespace = kubernetes_namespace.monitoring.metadata.0.name
  replicas  = var.grafana_replicas
}