resource "kubectl_manifest" "letsencrypt_dns_issuer" {
  yaml_body = yamlencode({
    apiVersion = "cert-manager.io/v1",
    kind       = "ClusterIssuer",
    metadata = {
      name      = "letsencrypt-dns-issuer",
      namespace = var.namespace
    },
    spec = {
      acme = {
        email  = "jani.aaltonen@outlook.com"
        server = "https://acme-v02.api.letsencrypt.org/directory"
        privateKeySecretRef = {
          name = "letsencrypt-dns-key"
        }
        solvers = [
          {
            dns01 = {
              cloudflare = {
                apiTokenSecretRef = {
                  name = kubernetes_secret_v1.cloudflare_dns_token.metadata.0.name
                  key  = "api-token"
                }
              }
            }
          }
        ]
      }
    }
  })

  depends_on = [helm_release.cert_manager]
}
