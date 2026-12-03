# A full copy of the homelab cluster for one PR (label `ephemeral-cluster`), in
# its own state, every platform hostname suffixed -pr-<N>. Same recipe
# (live/types/main.hcl) and core wiring as the staging cluster.

include "root" {
  path = find_in_parent_folders("root.hcl")
}

include "cluster" {
  path = find_in_parent_folders("cluster.hcl")
}

include "type" {
  path = "${get_repo_root()}/live/types/main.hcl"
}

locals {
  instance = read_terragrunt_config("${get_terragrunt_dir()}/instance.hcl").locals.name # "pr-<N>"
}

# One cache per PR: the state key depends on PR_NUMBER, and OpenTofu refuses to
# re-init a cache whose backend config changed. Still under .terragrunt-cache/,
# so gitignored.
download_dir = "${get_terragrunt_dir()}/.terragrunt-cache/${local.instance}"

terraform {
  source = "${get_repo_root()}//modules/10-cluster/scaleway"
}

# These win over the recipe's inputs.
inputs = merge(
  {
    cluster_name = local.instance
    env_suffix   = local.instance
    # Each ephemeral cluster orders its own *.staging.scalepack.fr wildcard;
    # prod Let's Encrypt's rate limit (5 duplicate certs/week) would be burnt by a
    # few PR clusters.
    letsencrypt_staging = true
  },
  # The PR's own head ref. Unset locally: infra_revision then auto-detects the
  # checked-out branch (variables.tf).
  { for k, v in { infra_revision = get_env("HEAD_REF", "") } : k => v if v != "" },
)
