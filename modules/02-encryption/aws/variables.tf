variable "aws_region" {
  description = "AWS region for the OpenBao auto-unseal KMS key. Defaults to the state bucket region to keep all AWS resources colocated."
  type        = string
  default     = "eu-west-3"
}

variable "workspace_name" {
  description = <<-EOT
    Only used in the KMS key's description, e.g. "02-encryption-aws-main". live/root.hcl passes
    it: "<root path flattened>-<instance>". The IAM user / KMS alias names
    do NOT come from it (local.unseal_name is frozen, see main.tf).
  EOT
  type        = string
}
