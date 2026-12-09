# One copy of a secret per consumer. A namespace reads only
# kv/apps/<its own name>/*, so giving it a secret means writing it there:
# adding or removing a consumer is a line in the caller's map, never a policy.
#
# Shared by openbao/secrets (values from a SOPS file, applied by a human) and
# openbao/managed (values minted by Terraform: random or from the core's
# outputs, applied by Crossplane). The value is declared once; every copy
# follows in the same apply.

terraform {
  required_providers {
    vault = {
      source  = "hashicorp/vault"
      version = "~> 5.0"
    }
  }
}

locals {
  # name and namespaces are not secret, but they come out of a sensitive variable.
  copies = nonsensitive(toset(flatten([
    for name, s in var.secrets : [for ns in s.consumers : "${ns}/${name}"]
  ])))
}

resource "vault_kv_secret_v2" "copy" {
  for_each = local.copies

  mount = var.mount
  name  = "apps/${each.key}"

  # key = "<namespace>/<name>", and the name may itself hold slashes.
  data_json = jsonencode(var.secrets[join("/", slice(split("/", each.key), 1, length(split("/", each.key))))].data)
}
