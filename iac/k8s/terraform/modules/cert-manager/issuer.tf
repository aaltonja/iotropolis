resource "kubectl_manifest" "self_signed_issuer" {
  yaml_body = yamlencode({
    apiVersion = "cert-manager.io/v1",
    kind       = "ClusterIssuer",
    metadata = {
      name      = "self-signed-issuer",
      namespace = var.namespace
    },
    spec = {
      selfSigned = {}
    }
  })

  depends_on = [helm_release.cert_manager]
}
