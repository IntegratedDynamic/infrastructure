# kind.yml's on-every-PR validation of the platform-apps DAG against a
# disposable kind cluster. Needs Docker + kind and a root-capable
# cloud-provider-kind. Its state dies with the cluster, so this unit replaces the
# shared s3 backend with a local one (gitignored *.tfstate).

include "root" {
  path = find_in_parent_folders("root.hcl")
}

include "cluster" {
  path = find_in_parent_folders("cluster.hcl")
}

include "type" {
  path = "${get_repo_root()}/live/types/kind.hcl"
}

terraform {
  source = "${get_repo_root()}//modules/10-cluster/kind"
}

remote_state {
  backend = "local"

  generate = {
    path      = "backend.tf"
    if_exists = "overwrite_terragrunt"
  }

  config = {
    path = "${get_terragrunt_dir()}/terraform.tfstate"
  }
}

# The PR's own head ref, so a PR touching the platform-apps chart is validated
# against ITS OWN changes. Unset locally: auto-detects the branch.
inputs = { for k, v in { infra_revision = get_env("HEAD_REF", "") } : k => v if v != "" }
