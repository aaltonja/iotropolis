resource "kubernetes_secret_v1" "cloudflare_dns_token" {
  metadata {
    name      = "cloudflare-dns-token"
    namespace = var.namespace
  }

  data = {
    api-token = var.cloudflare_dns_api_token
  }

  type = "Opaque"
}