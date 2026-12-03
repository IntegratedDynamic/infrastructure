terraform {
  # State in the cluster itself (a Secret of crossplane-system), on purpose: what
  # it describes (the mirror organization and its repositories) lives on Forgejo's
  # volume, which a cluster `down` deletes and nothing backs up -- the mirrors are
  # copies of GitHub. A state that outlived them made every plan of a rebuilt
  # cluster fail on "organization not found" (2026-12-03). Now both die together
  # and a fresh cluster creates everything again.
  #
  # Only Crossplane applies this root. The former state bucket
  # (id-terraform-state-forgejo-managed) is no longer written.
  backend "kubernetes" {
    secret_suffix     = "forgejo-managed"
    namespace         = "crossplane-system"
    in_cluster_config = true
  }

  required_providers {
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
