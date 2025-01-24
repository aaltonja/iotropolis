output "cluster_issuer" {
  value = kubectl_manifest.self_signed_issuer.name
}