terraform {
  backend "s3" {
    bucket       = "iotropolis-terraform-state"
    key          = "k8s/terraform.tfstate"
    region       = "eu-north-1"
    profile      = "iotropolis"
    use_lockfile = true
  }
}
