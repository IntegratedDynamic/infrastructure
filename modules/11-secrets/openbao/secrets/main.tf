# The external secrets of the catalog, each written once, at kv/apps/<name>.
# Who may read it (`consumers`) is turned into policies by openbao/managed, which
# reads the same file: this root's identity cannot write policies.
resource "vault_kv_secret_v2" "secret" {
  # Names are not secret, but they come out of a sensitive variable.
  for_each = nonsensitive(toset(keys(var.secrets)))

  mount     = "kv"
  name      = "apps/${each.key}"
  data_json = jsonencode(var.secrets[each.key].data)
}

# The former per-namespace copies (kv/apps/<namespace>/<name>). Forgotten, not
# destroyed: readers still use them until they switch (../MIGRATION.md).
removed {
  from = module.copies.vault_kv_secret_v2.copy
  lifecycle {
    destroy = false
  }
}
