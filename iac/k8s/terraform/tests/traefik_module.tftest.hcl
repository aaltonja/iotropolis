mock_provider "helm" {}
mock_provider "kubernetes" {}
mock_provider "kubectl" {}
mock_provider "null" {}

run "traefik_gateway" {
  command = plan

  module {
    source = "./modules/traefik"
  }

  variables {
    cluster_issuer = "test-issuer"
    root_domain    = "example.com"
  }

  assert {
    condition     = helm_release.traefik.name == "traefik"
    error_message = "The Traefik Helm release must be present in the plan."
  }

  assert {
    condition     = kubectl_manifest.gateway_api_crds.yaml_body != ""
    error_message = "The Gateway API CRD bundle must be present in the plan."
  }

  assert {
    condition = (
      yamldecode(kubectl_manifest.gateway.yaml_body).kind == "Gateway" &&
      yamldecode(kubectl_manifest.gateway.yaml_body).spec.listeners[0].port == 8000 &&
      yamldecode(kubectl_manifest.gateway.yaml_body).spec.listeners[0].protocol == "HTTP" &&
      yamldecode(kubectl_manifest.gateway.yaml_body).spec.listeners[1].port == 8443 &&
      yamldecode(kubectl_manifest.gateway.yaml_body).spec.listeners[1].protocol == "HTTPS"
    )
    error_message = "The Gateway must define HTTP on port 8000 and HTTPS on port 8443."
  }
}
