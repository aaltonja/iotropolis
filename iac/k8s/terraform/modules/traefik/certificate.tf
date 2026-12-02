resource "kubectl_manifest" "wildcard_cert" {
  yaml_body = yamlencode({
    apiVersion = "cert-manager.io/v1"
    kind       = "Certificate"
    metadata = {
      name      = "iotropolis-wildcard"
      namespace = var.namespace
    }
    spec = {
      secretName = "iotropolis-wildcard-tls"
      issuerRef = {
        name = var.cluster_issuer
        kind = "ClusterIssuer"
      }
      dnsNames = ["*.${var.root_domain}"]
    }
  })

  depends_on = [helm_release.traefik]
}
