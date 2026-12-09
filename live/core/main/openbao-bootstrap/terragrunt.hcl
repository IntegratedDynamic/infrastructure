# One-time setup of OpenBao, not part of any cluster's life: it is already in
# place on every cluster restored from a snapshot, so nothing runs it on a new
# cluster. Needs a live OpenBao and a root token, which is never stored: pass
# it for that one run (TF_VAR_root_token).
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
# no port-forward is needed. `-var vault_address=http://127.0.0.1:<port>/` still
# overrides it (e.g. while the route itself is what is being debugged).
inputs = {
  vault_address = "https://openbao.${local.wiring.inputs.domain}/"
}
