# The catalog of external secrets: what each one is and who reads it. The unit
# fills it from live/core/main/openbao-secrets/secrets.sops.yaml (values
# encrypted, names and consumers in clear).
variable "secrets" {
  description = <<-EOT
    Secret name => its fields and the namespaces that read it. Each secret is
    written to kv/apps/<namespace>/<name> for every consumer, so a namespace
    only ever reads kv/apps/<its own name>/*.
  EOT
  type = map(object({
    data      = map(string)
    consumers = list(string)
  }))
  sensitive = true
  default   = {}
}
