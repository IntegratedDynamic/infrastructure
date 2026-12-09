# The external secrets of the platform (a Slack token, a GitHub App key...): what
# each one is and which namespaces read it. Second moment of OpenBao, the one you
# play:
#   sops live/core/main/openbao-secrets/secrets.sops.yaml   # add / edit
#   mise run openbao-secrets apply
# See modules/11-secrets/openbao/secrets/README.md.
include "root" {
  path = find_in_parent_folders("root.hcl")
}

terraform {
  source = "${get_repo_root()}//modules/11-secrets/openbao/secrets"
}

locals {
  wiring  = read_terragrunt_config("${get_terragrunt_dir()}/../wiring.hcl")
  catalog = "${get_terragrunt_dir()}/secrets.sops.yaml"

  # Lock files and validation (CI) need no value, and no access to the KMS key.
  decrypt = !contains(["init", "providers", "validate"], get_terraform_command()) && fileexists(local.catalog)
}

inputs = {
  # OpenBao through its public route, like the UI and the OIDC login.
  vault_address = "https://openbao.${local.wiring.inputs.domain}/"

  secrets = local.decrypt ? yamldecode(sops_decrypt_file(local.catalog)) : {}
}
