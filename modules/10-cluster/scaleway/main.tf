resource "scaleway_vpc_private_network" "cluster" {}

# Scaleway rejects a new cluster sharing a name with one still in a
# terminal-but-not-gone state — confirmed live 2026-08-20: a previous
# "scaleway-homelab" cluster got wedged in `deleting` for 9+ hours (an
# orphaned instance server still holding 2 block volumes, itself stuck
# `archived`, blocked Scaleway's own cascade cleanup) and blocked recreation
# under the same name the whole time. random_id is stable across applies
# (only regenerates on explicit -replace), so this doesn't rename the
# cluster on every apply — it just guarantees a fresh name if a future
# delete gets wedged again. var.cluster_name stays the stable local kubectl
# context name (null_resource.update_kubeconfig below), independent of the
# actual Scaleway resource name.
resource "random_id" "cluster_suffix" {
  byte_length = 2
}

locals {
  cluster_resource_name = "${var.cluster_name}-${random_id.cluster_suffix.hex}"
}

resource "scaleway_k8s_cluster" "this" {
  name    = local.cluster_resource_name
  version = var.k8s_version

  auto_upgrade {
    enable                        = true
    maintenance_window_start_hour = 2
    maintenance_window_day        = "any"
  }

  # scale_down_delay_after_add raised from Scaleway's own 10m default
  # (confirmed live 2026-08-26, three separate fresh-boot cycles with
  # var.node_count = 2): this is the window during which Cluster Autoscaler
  # won't evaluate scale-down AT ALL after the last scale-up -- exactly the
  # class of "just booted" protection this needs, since on a fresh cluster
  # BOTH nodes are scale-up events (the initial pool creation itself), so
  # this delay alone covers the whole "still converging" window without
  # touching scale_down_unneeded_time (left at its 10m default, deliberately
  # -- that knob governs ongoing/steady-state scale-down responsiveness for
  # the cluster's entire later life, not just this boot window, and
  # widening it would be a much broader change than the actual problem
  # calls for). Confirmed live: a 10m delay let the second node get marked
  # unneeded and removed mid-convergence (observed at 6m30s and 13m into
  # separate runs, both while the initial ~30-Application ArgoCD tree sync
  # was still active), measurably slowing several wait-gates
  # (module.wait_networking_healthy: 5m21s-5m30s baseline vs 9-11+ minutes
  # on the runs this hit). A run where scale-down happened to land after
  # wait_networking_healthy finished (~15 min in) showed zero impact -- 20m
  # targets comfortably past every observed convergence window today.
  #
  # Every OTHER field pinned explicitly to Scaleway's own current defaults
  # (confirmed live via `terraform plan`'s own refreshed state and the
  # scaleway provider's schema, 2026-08-26) rather than left unset --
  # `autoscaler_config`'s attributes are plain optional, none computed, so
  # an unset field is sent to the API as Go's zero value (empty string,
  # false, 0), not "leave Scaleway's default alone". Leaving e.g.
  # scale_down_unneeded_time unset here would have silently sent "" (an
  # invalid duration) instead of preserving its actual "10m" default.
  autoscaler_config {
    scale_down_delay_after_add       = "20m"
    balance_similar_node_groups      = false
    disable_scale_down               = false
    estimator                        = "binpacking"
    expander                         = "random"
    expendable_pods_priority_cutoff  = 0
    ignore_daemonsets_utilization    = false
    max_graceful_termination_sec     = 0
    scale_down_unneeded_time         = "10m"
    scale_down_utilization_threshold = 0.5
    skip_nodes_with_local_storage    = false
  }

  cni                = "cilium"
  type               = "kapsule"
  private_network_id = scaleway_vpc_private_network.cluster.id

  delete_additional_resources = true

  tags = ["homelab", "terraform"]
}

# Replaces Scaleway's auto-managed "Kapsule default security group" on the
# node pool below — that group ships with ZERO inbound rules and a
# default-drop policy, meaning nothing reaches a node's public IP directly
# at all. Confirmed live 2026-08-09 investigating why the WireGuard
# NodePort (gitops repo's services/platform/wireguard) never received a
# single packet despite correct Kubernetes-level config (Service,
# NetworkPolicy) — this sits below Kubernetes entirely, at the instance
# level, so nothing in-cluster could have fixed it.
#
# Same default-drop inbound posture as Scaleway's own default, plus
# exactly one explicit allow. 80/443 keep working unaffected either way —
# that traffic arrives via the LB over Scaleway's internal path, never
# subject to this instance-level firewall.
#
# COUPLING: each port below must match its gitops chart's
# server.nodePort exactly — same "two systems kept in sync by convention"
# pattern already used for 11-secrets/openbao/managed's secrets_sync_github
# vs. that repo's apps/secrets-sync/values.yaml. Changing one without the
# other silently breaks the tunnel again, the same way this whole
# investigation started.
resource "scaleway_instance_security_group" "cluster_nodes" {
  name        = "${local.cluster_resource_name}-nodes"
  description = "Explicit inbound allowlist for cluster nodes' public IPs — see main.tf's comment on this resource."

  inbound_default_policy  = "drop"
  outbound_default_policy = "accept"
  enable_default_security = true

  inbound_rule {
    action   = "accept"
    protocol = "UDP"
    port     = 30820 # gitops: services/platform/wireguard-site-to-site/config/values.yaml server.nodePort
  }

  inbound_rule {
    action   = "accept"
    protocol = "UDP"
    port     = 30821 # gitops: services/platform/wireguard-exit/config/values.yaml server.nodePort
  }
}

resource "scaleway_k8s_pool" "default" {
  cluster_id = scaleway_k8s_cluster.this.id
  name       = "default"
  # Bumped DEV1-M (3 vCPU/4GB) -> DEV1-L (4 vCPU/8GB) 2026-08-20: confirmed
  # live that DEV1-M was routinely hitting MemoryPressure/evicting pods
  # during a full ArgoCD tree sync -- the more waves ArgoCD advances
  # through, the more DaemonSets (Cilium, node-exporter, Alloy, ...) run a
  # pod on every node, compounding the same small-node pressure. Doubling
  # RAM at roughly double the price (~15€ -> ~31€/mo/node) is the
  # proportionate fix; create_before_destroy below means this replaces the
  # pool without a bare window.
  node_type         = "DEV1-L"
  security_group_id = scaleway_instance_security_group.cluster_nodes.id
  # Put whatever number is required to avoid node pressure signals during startup: https://kubernetes.io/docs/concepts/scheduling-eviction/node-pressure-eviction/
  # Node pressure during startup can end-up with unexcepted race conditions.
  size        = var.node_count
  min_size    = 1
  max_size    = 5
  autoscaling = true
  autohealing = true

  lifecycle {
    create_before_destroy = true
  }
}

# ------------------------------------------------------------
# Optional ressource, mainly for local debugging capabilities.

locals {
  cluster_uuid = split("/", scaleway_k8s_cluster.this.id)[1]
}

resource "null_resource" "update_kubeconfig" {
  count = var.update_kubeconfig ? 1 : 0

  triggers = {
    cluster_id   = scaleway_k8s_cluster.this.id
    context_name = var.cluster_name
  }

  depends_on = [scaleway_k8s_pool.default]

  provisioner "local-exec" {
    command = <<-EOT
      scw k8s kubeconfig install ${local.cluster_uuid}
      # Override any pre-existing context with the target name, then rename.
      kubectl config delete-context "${var.cluster_name}" 2>/dev/null || true
      kubectl config rename-context "${scaleway_k8s_cluster.this.name}-${local.cluster_uuid}" "${var.cluster_name}"
    EOT
  }
}

# Everything that lives inside Kubernetes. One module so a hard destroy is one
# native command: `terragrunt state rm module.bootstrap`, then destroy.
module "bootstrap" {
  source = "./bootstrap"

  # What lives in Kubernetes waits for the node pool. Not a depends_on on the
  # module: it would defer its data sources, and a count depends on one.
  node_pool_id = scaleway_k8s_pool.default.id

  kube_host  = scaleway_k8s_cluster.this.kubeconfig[0].host
  kube_token = scaleway_k8s_cluster.this.kubeconfig[0].token

  core_storage = var.core_storage
  core_unseal  = var.core_unseal
  core_dns     = var.core_dns

  domain                     = var.domain
  env_suffix                 = var.env_suffix
  domains                    = var.domains
  gitops_revision            = var.gitops_revision
  infra_revision             = var.infra_revision
  letsencrypt_staging        = var.letsencrypt_staging
  wait_all_domains_healthy   = var.wait_all_domains_healthy
  argocd_admin_password_hash = var.argocd_admin_password_hash
}
