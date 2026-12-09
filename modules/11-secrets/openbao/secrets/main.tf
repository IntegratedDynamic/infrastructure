# External secrets, one copy per consumer. A namespace reads only
# kv/apps/<its own name>/*, so giving it a secret means writing it there:
# adding or removing a consumer is a line in the catalog, never a policy.
#
# The value is edited once (secrets.sops.yaml); every copy follows in the same
# apply. Removing a consumer (or a secret) deletes its copy.

locals {
  # name and namespaces are not secret, but they come out of a sensitive variable.
  copies = nonsensitive(toset(flatten([
    for name, s in var.secrets : [for ns in s.consumers : "${ns}/${name}"]
  ])))
}

resource "vault_kv_secret_v2" "copy" {
  for_each = local.copies

  mount = "kv"
  name  = "apps/${each.key}"

  data_json = jsonencode(var.secrets[element(split("/", each.key), 1)].data)
}
