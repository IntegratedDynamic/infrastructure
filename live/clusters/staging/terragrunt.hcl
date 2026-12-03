# The homelab's live Scaleway Kapsule cluster, *.staging.scalepack.fr.
# Costs real money (cluster + node pool + LB + block storage).

include "root" {
  path = find_in_parent_folders("root.hcl")
}

include "cluster" {
  path = find_in_parent_folders("cluster.hcl")
}

include "type" {
  path = "${get_repo_root()}/live/types/main.hcl"
}

terraform {
  source = "${get_repo_root()}//modules/10-cluster/scaleway"
}

# This cluster's own identity. Changing it replaces the live cluster.
inputs = {
  cluster_name = "scaleway-homelab"
}
