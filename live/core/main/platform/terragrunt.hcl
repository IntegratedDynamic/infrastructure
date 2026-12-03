# The platform a cluster needs to exist (docs/core.md): one state for all of it.
include "root" {
  path = find_in_parent_folders("root.hcl")
}

include "state_buckets" {
  path = "state-buckets.hcl"
}

include "tool_buckets" {
  path = "tool-buckets.hcl"
}

include "identities" {
  path = "identities.hcl"
}

terraform {
  source = "${get_repo_root()}//modules/core"
}

inputs = {
  # Name of this core. It ends the name of the IAM resources it creates, so
  # changing it renames them.
  core_name = "main"

  project_id      = "6283c05b-a4c7-4f83-a75f-83adad236d54"
  organization_id = "6283c05b-a4c7-4f83-a75f-83adad236d54"
  region          = "fr-par"

  aws_region = "eu-west-3"
  # `aws sso login --profile infrastructure` first.
  aws_profile = "infrastructure"
}
