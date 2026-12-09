# Not part of the platform state: it needs a live cluster (OpenBao) and a root
# token. Run it when a new cluster is bootstrapped:
#   mise run openbao-bootstrap plan|apply
# See modules/11-secrets/openbao/bootstrap/README.md.
include "root" {
  path = find_in_parent_folders("root.hcl")
}

terraform {
  source = "${get_repo_root()}//modules/11-secrets/openbao/bootstrap"
}

locals {
  wiring = read_terragrunt_config("${get_terragrunt_dir()}/../wiring.hcl")
}

# OpenBao through its public route (the same one the UI and OIDC login use), so
# no port-forward is needed. A gitignored local.auto.tfvars, or
# `-var vault_address=http://127.0.0.1:<port>/`, still overrides it (e.g. while
# the route itself is what is being debugged).
inputs = {
  vault_address = "https://openbao.${local.wiring.inputs.domain}/"
}
