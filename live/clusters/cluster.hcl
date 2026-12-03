# Included by every cluster unit: the link to the core it runs on, and the
# opt-in for `run --all`.
#
# Terragrunt reads the core's outputs from its state (AWS_ACCESS_KEY_ID /
# AWS_SECRET_ACCESS_KEY), so the core must have been applied first. The cluster
# modules declare the matching variables and keep only the attributes they use.

locals {
  core     = "main" # the one place that says which core the clusters run on
  core_dir = "${get_repo_root()}/live/core/${local.core}"
}

dependency "core" {
  config_path = "${local.core_dir}/platform"

  # Commands that need no value of the core (and no state credentials): lock
  # files and validation, as in CI.
  skip_outputs                            = contains(["init", "providers", "validate"], get_terraform_command())
  mock_outputs                            = { storage = {}, encryption = {}, dns = {} }
  mock_outputs_allowed_terraform_commands = ["init", "providers", "validate"]
}

inputs = merge(read_terragrunt_config("${local.core_dir}/wiring.hcl").inputs, {
  core_storage = dependency.core.outputs.storage
  core_unseal  = dependency.core.outputs.encryption
  core_dns     = dependency.core.outputs.dns
})

# A paid cluster, or Docker + kind: `run --all` leaves the clusters alone unless
# given --feature=cluster=true. Running a cluster from its own folder always works.
feature "cluster" {
  default = false
}

exclude {
  if      = !feature.cluster.value
  actions = ["all_except_output"]
}
