# Documented in ../variables.tf.

variable "node_pool_id" {
  type = string
}

variable "kube_host" {
  description = "API server of the cluster the parent module creates."
  type        = string
}

variable "kube_token" {
  type      = string
  sensitive = true
}

variable "domain" {
  type = string
}

variable "env_suffix" {
  type     = string
  default  = ""
  nullable = false
}

variable "domains" {
  type = map(object({
    source        = optional(string, "infra")
    value_files   = optional(list(string), [])
    parameters    = optional(list(object({ name = string, value = string })), [])
    needs_crds    = optional(bool, false)
    needs_secrets = optional(bool, false)
    needs_backups = optional(bool, false)
    # Keep in sync with modules/platform-apps-dag/variables.tf: an attribute
    # missing from this object type is silently DROPPED on conversion (no
    # error), turning its needs_* gate into a no-op. That is exactly how
    # needs_networking_controllers/needs_grafana were inert from
    # d2cbdbc (2026-09-17) until this fix.
    needs_networking_controllers = optional(bool, false)
    needs_grafana                = optional(bool, false)
    needs_keda                   = optional(bool, false)
    depends_on_ids               = optional(list(string), [])
    namespace                    = optional(string, "argocd")
  }))
}

variable "gitops_revision" {
  type    = string
  default = "main"
}

variable "infra_revision" {
  type    = string
  default = null
}

variable "letsencrypt_staging" {
  type    = bool
  default = false
}

variable "wait_all_domains_healthy" {
  type    = bool
  default = true
}

variable "argocd_admin_password_hash" {
  type = string
  # Dead as of the switch to OIDC login (argocd.tf sets admin.enabled:
  # "false" and comments out the Infisical fetch) -- nothing consumes this value
  # anymore. Default restored so a plain `-var-file` apply (CI included) doesn't
  # fail on "no value for required variable" for a variable no resource reads.
  default = ""
}

variable "core_storage" {
  type = object({
    bucket_name                = string
    workload_access_key        = string
    workload_secret_key        = string
    velero_workload_access_key = string
    velero_workload_secret_key = string
    thanos_bucket_name         = string
    thanos_workload_access_key = string
    thanos_workload_secret_key = string
    loki_workload_access_key   = string
    loki_workload_secret_key   = string
    tempo_workload_access_key  = string
    tempo_workload_secret_key  = string
  })
}

variable "core_unseal" {
  type = object({
    openbao_unseal_access_key_id     = string
    openbao_unseal_secret_access_key = string
  })
}

variable "core_dns" {
  type = object({
    access_key = string
    secret_key = string
  })
}
