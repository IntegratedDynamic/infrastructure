# Not part of the platform state: it needs a live cluster (OpenBao) and a root
# token. Applied by hand, rarely: modules/11-secrets/openbao/bootstrap/README.md.
include "root" {
  path = find_in_parent_folders("root.hcl")
}

terraform {
  source = "${get_repo_root()}//modules/11-secrets/openbao/bootstrap"
}
