terraform {
  # State in its own Scaleway bucket (00-foundation/scaleway, state_buckets["forgejo_managed"]),
  # one bucket per root, like 14-sso/managed. The bucket must exist before the first apply.
  backend "s3" {
    bucket                      = "id-terraform-state-forgejo-managed"
    region                      = "fr-par"
    workspace_key_prefix        = "forgejo/managed"
    key                         = "terraform.tfstate"
    encrypt                     = true
    use_lockfile                = true
    skip_credentials_validation = true
    skip_region_validation      = true
    skip_requesting_account_id  = true
    skip_s3_checksum            = true
    use_path_style              = true
    endpoints = {
      s3 = "https://s3.fr-par.scw.cloud"
    }
  }

  required_providers {
    aws = {
      source  = "hashicorp/aws"
      version = "~> 6.0"
    }
    forgejo = {
      source  = "svalabs/forgejo"
      version = "~> 1.7"
    }
  }
}

# Authenticates with the forgejo-admin account (basic auth), the one the chart
# already creates (secret forgejo-admin). The password reaches this root as
# TF_VAR_forgejo_admin_password, never a committed value.
provider "forgejo" {
  host     = var.forgejo_url
  username = "forgejo-admin"
  password = var.forgejo_admin_password
}
