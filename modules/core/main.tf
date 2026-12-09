# The platform a cluster needs to exist, in one state (docs/core.md). Each
# domain is a module; this file only wires them. Values: live/core/<core>/.
#
# The domain modules live in the infra-modules repo (a `source` cannot use a
# variable, hence the literal URL; `?ref=main` until the modules are tagged).
#
# The "<old root path>-<core>" names are the ones the live IAM resources already
# carry, from when each domain was its own root.

# The AWS bucket and the GitHub OIDC role.
module "foundation_aws" {
  source = "git::https://github.com/IntegratedDynamic/infra-modules.git//00-foundation/aws?ref=main"

  region = var.aws_region
}

# One bucket per Terraform state.
module "state_buckets" {
  source = "git::https://github.com/IntegratedDynamic/infra-modules.git//00-foundation/scaleway?ref=main"

  project_id    = var.project_id
  region        = var.region
  state_buckets = var.state_buckets
}

module "iam_ci_aws" {
  source = "git::https://github.com/IntegratedDynamic/infra-modules.git//01-iam/bootstrap/aws?ref=main"

  region                  = var.aws_region
  state_access_policy_arn = module.foundation_aws.terraform_state_access_policy_arn
}

module "iam_ci_scaleway" {
  source = "git::https://github.com/IntegratedDynamic/infra-modules.git//01-iam/bootstrap/scaleway?ref=main"

  project_id      = var.project_id
  organization_id = var.organization_id
}

module "iam_workload" {
  source = "git::https://github.com/IntegratedDynamic/infra-modules.git//01-iam/workload/scaleway?ref=main"

  project_id     = var.project_id
  identities     = var.identities
  workspace_name = "01-iam-workload-scaleway-${var.core_name}"
}

# KMS key and IAM user of OpenBao's auto-unseal (AWS).
module "encryption" {
  source = "git::https://github.com/IntegratedDynamic/infra-modules.git//02-encryption/aws?ref=main"

  aws_region     = var.aws_region
  workspace_name = "02-encryption-aws-${var.core_name}"
}

# Tool buckets (backups, metrics, logs, registry...) and their identities.
module "storage" {
  source = "git::https://github.com/IntegratedDynamic/infra-modules.git//03-storage/scaleway?ref=main"

  project_id     = var.project_id
  region         = var.region
  buckets        = var.buckets
  workspace_name = "03-storage-scaleway-${var.core_name}"
}

# The external-dns identity.
module "dns" {
  source = "git::https://github.com/IntegratedDynamic/infra-modules.git//05-dns/scaleway?ref=main"

  project_id     = var.project_id
  workspace_name = "05-dns-scaleway-${var.core_name}"
}
