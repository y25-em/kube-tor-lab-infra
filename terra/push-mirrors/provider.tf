terraform {
  required_version = ">= 1.17.0"

  required_providers {
    forgejo = {
      source  = "jamesbraid/forgejo"
      version = "= 1.7.0"
    }
  }
}

provider "forgejo" {
  alias     = "mirror"
  host      = var.forgejo_host
  api_token = var.forgejo_api_token
}
