variable "core_name" {
  description = "Name of this core (\"main\"). Ends the name of the IAM resources it creates: changing it renames them in place."
  type        = string
}

variable "project_id" {
  description = "Scaleway project everything of this core lives in."
  type        = string
}

variable "organization_id" {
  description = "Scaleway organization (IAM permissions of the CI identity)."
  type        = string
}

variable "region" {
  description = "Scaleway region of the buckets."
  type        = string
}

variable "aws_region" {
  type = string
}

variable "aws_profile" {
  description = "AWS CLI profile (`aws sso login --profile <it>`). Explicit, so that it wins over AWS_ACCESS_KEY_ID, which here holds the Scaleway state key."
  type        = string
}

variable "state_buckets" {
  description = "Map of root-module slug => its dedicated Terraform state bucket config."
  type = map(object({
    bucket_name                        = string
    region                             = optional(string)
    noncurrent_version_expiration_days = optional(number)
    # Whether this bucket gets its own dedicated identity (module default:
    # true — a basic CRUD-on-this-bucket-only role is what every root needs
    # at minimum). Set false for a root that already has, or will get, a
    # broader identity of its own in 01-iam/ instead.
    create_identity = optional(bool, true)
  }))
}

variable "buckets" {
  description = "Map of bucket key => config. The five lifecycle fields are optional per-entry overrides of the shared defaults below (e.g. a short-retention bucket that doesn't need backup/velero's 365d + GLACIER treatment) — omit them to inherit the root-level vars."
  type = map(object({
    bucket_name            = string
    identity_app_prefix    = string
    identity_policy_prefix = string
    identity_purpose       = string
    api_key_purpose        = string
    api_key_consumer       = string

    versioning_enabled             = optional(bool)
    retention_days                 = optional(number)
    noncurrent_version_expiry_days = optional(number)
    cold_storage_enabled           = optional(bool)
    cold_storage_transition_days   = optional(number)
    expiration_enabled             = optional(bool)
  }))
}

variable "identities" {
  description = "Map of identity key => config."
  type = map(object({
    purpose               = string
    policy_description    = string
    api_key_rotation_days = optional(number, 365)
    rules = list(object({
      project_ids          = optional(list(string))
      organization_id      = optional(string)
      permission_set_names = list(string)
    }))
  }))
}
