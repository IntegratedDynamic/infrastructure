# Do not delete or rename this file (nor any .tf of a root Crossplane applies):
# provider-opentofu pulls new code over its working directory without removing
# files that are gone. The former copies.tf stayed there and broke the plan
# ("Removed resource block still exists"), until the pod is replaced. Emptying a
# file is safe, removing it is not.

# The former per-namespace copies, forgotten and not destroyed: the Workspace
# cannot delete kv/apps/*, and readers use them until they switch.
removed {
  from = module.copies.vault_kv_secret_v2.copy
  lifecycle {
    destroy = false
  }
}
