# The catalog of external secrets: what each one is and who reads it. The unit
# fills it from live/core/main/openbao-secrets/secrets.sops.yaml (values
# encrypted, names and consumers in clear).
variable "secrets" {
  description = <<-EOT
    Secret name => its fields and the namespaces that read it. Each secret is
    written once, to kv/apps/<name>. `consumers` do not copy it: they are what
    openbao/managed generates the read policies from.
  EOT
  type = map(object({
    data      = map(string)
    consumers = list(string)
  }))
  sensitive = true
  default   = {}

  validation {
    condition     = alltrue([for name, s in var.secrets : can(regex("^[A-Za-z0-9][A-Za-z0-9_.-]*(/[A-Za-z0-9][A-Za-z0-9_.-]*)*$", name))])
    error_message = "A secret name is a path (segments separated by '/'): letters, digits, '_', '.', '-'."
  }

  validation {
    # eso-generated is the object ESO generates in-cluster (CLAUDE.md "Internal vs
    # external secrets"); Terraform never declares it.
    condition     = alltrue([for name, s in var.secrets : !contains(split("/", name), "eso-generated")])
    error_message = "'eso-generated' is reserved for secrets ESO generates in the cluster."
  }

  validation {
    condition     = alltrue([for name, s in var.secrets : length(s.consumers) > 0])
    error_message = "A secret with no consumer is an orphan value in OpenBao: give it at least one namespace."
  }

  validation {
    condition     = alltrue([for name, s in var.secrets : alltrue([for ns in s.consumers : can(regex("^[a-z0-9]([-a-z0-9]*[a-z0-9])?$", ns))])])
    error_message = "A consumer is a Kubernetes namespace name (lowercase, digits, '-')."
  }

  validation {
    condition     = alltrue([for name, s in var.secrets : length(s.data) > 0])
    error_message = "A secret needs at least one field in `data`."
  }
}
