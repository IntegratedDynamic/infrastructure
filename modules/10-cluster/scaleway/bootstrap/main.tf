# The core platform this cluster runs on (buckets, unseal key, DNS identity) arrives
# as variables.core_*, from the core state, through Terragrunt: see
# live/clusters/cluster.hcl.

# Stands for the parent's node pool: what must not exist before the nodes (and
# must be destroyed before them) depends on it.
resource "terraform_data" "node_pool" {
  input = var.node_pool_id
}

resource "kubernetes_namespace" "openbao" {
  metadata {
    name = "openbao"
  }
  depends_on = [terraform_data.node_pool]
}

resource "kubernetes_secret" "scaleway_s3_credentials" {
  metadata {
    name      = "scaleway-s3-credentials"
    namespace = kubernetes_namespace.openbao.metadata[0].name
  }

  data = {
    bucket                = var.core_storage.bucket_name
    AWS_ACCESS_KEY_ID     = var.core_storage.workload_access_key
    AWS_SECRET_ACCESS_KEY = var.core_storage.workload_secret_key
  }
}

# AWS credentials OpenBao reads at startup for KMS auto-unseal (seal "awskms").
# Sourced here — outside OpenBao — by necessity: OpenBao can't supply the very
# creds it needs to unseal itself (chicken-and-egg). Key names (access_key/
# secret_key) mirror scaleway-s3-credentials so the OpenBao chart's
# extraSecretEnvironmentVars mapping stays uniform.
resource "kubernetes_secret" "openbao_unseal_aws" {
  metadata {
    name      = "openbao-unseal-aws"
    namespace = kubernetes_namespace.openbao.metadata[0].name
  }

  data = {
    AWS_ACCESS_KEY_ID     = var.core_unseal.openbao_unseal_access_key_id
    AWS_SECRET_ACCESS_KEY = var.core_unseal.openbao_unseal_secret_access_key
  }
}

# ── Secrets/monitoring/backups direct provisioning (infra#84) ───────────────
#
# monitoring/velero namespaces: Terraform-managed for the same reason
# kubernetes_namespace.openbao above already was — the Secrets below must
# exist before ArgoCD's own CreateNamespace=true sync gets a chance to run,
# not after. external-secrets/secrets-sync namespaces get no such treatment
# (see argocd-platform-apps/README.md's "Namespace decision") since nothing
# Terraform-side writes into them.
resource "kubernetes_namespace" "monitoring" {
  metadata {
    name = "monitoring"
  }
  depends_on = [terraform_data.node_pool]
}

resource "kubernetes_namespace" "velero" {
  metadata {
    name = "velero"
  }
  depends_on = [terraform_data.node_pool]
}

# Confirmed live (2026-08-25, reproduced twice): destroying this namespace
# hangs indefinitely (~5min, then `terraform destroy` errors "context
# deadline exceeded") on Velero's own Restore custom resources (created by
# gitops repo's cert-restore/grafana-restore PreSync hooks), which carry
# `restores.velero.io/external-resources-finalizer` -- a finalizer only
# Velero's own controller ever removes, by reconciling it. Kubernetes gives
# no ordering guarantee that a namespace's contained custom resources get
# their finalizers processed before the controller that owns those
# finalizers is itself torn down as part of the SAME cascading namespace
# delete -- a genuine race, not just slowness (a longer timeout doesn't
# reliably fix it, since the controller can lose the race regardless of
# how long we wait). Since a `terraform destroy` tears down the whole
# cluster anyway, there's no external state left to protect by waiting for
# Velero's own cleanup -- this proactively strips finalizers from the
# known Restore objects right before the namespace itself is destroyed,
# instead of hoping the race goes the other way.
#
# Deliberately curl-based, not kubectl-based: this root's execution
# environment (an admin's machine, or CI, per this repo's own convention)
# is not guaranteed to have kubectl installed, only whatever the
# provisioner itself can assume -- curl ships on essentially every base
# OS/CI image already, kubectl does not. Named restore objects, not a
# discovery loop (`kubectl api-resources`/`get` equivalent), for the same
# reason -- there is no portable curl-only way to enumerate a CRD's
# instances without a JSON-parsing tool (jq etc.) that's just as
# unguaranteed as kubectl itself. Add to this list if a future gitops-repo
# PreSync restore hook creates another named Restore
# (services/platform/gateway/config's cert-restore and
# services/platform/monitoring/grafana-chart's grafana-restore are the
# only two today).
#
# Connection details are captured in `triggers` (not referenced directly
# in the provisioner) because a destroy-time provisioner may only
# reference `self` or input variables, never other resources -- Terraform
# can't guarantee those resources' state still exists during a partial
# destroy. Stashing them here at create time, read back via `self.triggers`
# at destroy time, is the standard workaround.
#
# Two attempts to get this ordering right, both confirmed live
# (2026-08-25):
#
# 1st attempt: depends_on = [kubernetes_namespace.velero] alone. Wrong --
# the namespace's OWN destroy is gated behind helm_release.argocd_platform_apps
# finishing its cascade-delete first (same secret-chain ordering fix as
# kubernetes_namespace.openbao above), which can take many minutes. With
# only the namespace as a dependency, Terraform was free to run this
# cleanup as early as possible in the whole destroy -- long before the
# namespace destroy was actually attempted.
#
# 2nd attempt: depends_on = [kubernetes_namespace.velero,
# helm_release.argocd_platform_apps]. ALSO wrong, in the opposite
# direction -- Terraform's actual rule is "A depends_on B" means A is
# destroyed BEFORE B, not after. Adding that release here made this
# cleanup run BEFORE argocd_platform_apps even starts destroying, not
# after it finishes -- earlier still than the 1st attempt. Confirmed live:
# the same 2 Restore objects got stuck again, because Velero's controller
# was still fully alive when the strip ran and simply re-added the
# finalizer on its own next reconcile (correct, expected behavior for a
# well-behaved operator watching a resource that isn't actually being
# deleted yet -- not a bug in Velero).
#
# The actual fix: this resource only needs `depends_on` the namespace (so
# it destroys immediately before it, same as ever). The ordering relative
# to argocd_platform_apps is enforced from the OTHER side instead --
# argocd.tf's helm_release.argocd_platform_apps now depends_on THIS
# resource, which (by the same rule, applied correctly this time) makes
# that release destroy BEFORE this cleanup, i.e. this cleanup runs AFTER
# that release's entire cascade-delete has already completed and Velero's
# pod is confirmed gone -- no controller left alive to re-add anything.
resource "null_resource" "velero_namespace_predelete_cleanup" {
  depends_on = [kubernetes_namespace.velero]

  triggers = {
    host      = var.kube_host
    token     = var.kube_token
    namespace = kubernetes_namespace.velero.metadata[0].name
  }

  provisioner "local-exec" {
    when       = destroy
    on_failure = continue

    # curl -k (skip TLS verify): acceptable here -- this cluster is
    # mid-destroy, and the token already came straight out of Terraform
    # state on the same machine, so skipping CA validation adds no
    # meaningful exposure. `|| true` per call: a 404 (object never
    # existed, e.g. a fresh cluster with no restore history yet) is a
    # normal outcome, not a failure.
    command = <<-EOT
      set -eu
      for name in cert-secrets-restore grafana-pvc-restore; do
        echo "Stripping finalizers from restores.velero.io/$name (if present) before namespace delete..."
        curl -sS -k -o /dev/null \
          -X PATCH \
          -H "Authorization: Bearer ${self.triggers.token}" \
          -H "Content-Type: application/merge-patch+json" \
          -d '{"metadata":{"finalizers":[]}}' \
          "${self.triggers.host}/apis/velero.io/v1/namespaces/${self.triggers.namespace}/restores/$name" \
          || true
      done
    EOT
  }
}

# thanos-objstore-config / loki-s3-credentials / tempo-s3-credentials /
# velero-scaleway-credentials: written directly here instead of via
# OpenBao+ESO's ExternalSecret round-trip (gitops repo's former
# monitoring/thanos-secret, loki-secret, tempo-secret, velero/secret charts
# — deleted, see platform-apps/README.md's "The secret-delivery pattern").
# Terraform already originates all four credentials (03-storage/scaleway's
# workload identities, received here as var.core_storage, the same outputs
# 11-secrets/openbao/managed also reads) so there's no reason to hand them
# to ESO just to hand them back — OpenBao stays the audited source of truth
# via 11-secrets/openbao/managed's own vault_kv_secret_v2 writes (unchanged,
# dual-written independently of this Secret).
resource "kubernetes_secret" "thanos_objstore_config" {
  metadata {
    name      = "thanos-objstore-config"
    namespace = kubernetes_namespace.monitoring.metadata[0].name
  }

  data = {
    # Matches gitops repo's former monitoring/thanos-secret ExternalSecret
    # template exactly (single objstore.yaml key, Thanos's own format:
    # https://thanos.io/tip/thanos/storage.md/#s3) — bucket/endpoint/region
    # kept in sync by hand with 03-storage/scaleway/env/*.tfvars' thanos
    # entry, same convention that chart's values.yaml already documented.
    "objstore.yaml" = yamlencode({
      type = "S3"
      config = {
        bucket     = var.core_storage.thanos_bucket_name
        endpoint   = "s3.fr-par.scw.cloud"
        region     = "fr-par"
        access_key = var.core_storage.thanos_workload_access_key
        secret_key = var.core_storage.thanos_workload_secret_key
      }
    })
  }
}

resource "kubernetes_secret" "loki_s3_credentials" {
  metadata {
    name      = "loki-s3-credentials"
    namespace = kubernetes_namespace.monitoring.metadata[0].name
  }

  data = {
    AWS_ACCESS_KEY_ID     = var.core_storage.loki_workload_access_key
    AWS_SECRET_ACCESS_KEY = var.core_storage.loki_workload_secret_key
  }
}

resource "kubernetes_secret" "tempo_s3_credentials" {
  metadata {
    name      = "tempo-s3-credentials"
    namespace = kubernetes_namespace.monitoring.metadata[0].name
  }

  data = {
    AWS_ACCESS_KEY_ID     = var.core_storage.tempo_workload_access_key
    AWS_SECRET_ACCESS_KEY = var.core_storage.tempo_workload_secret_key
  }
}

resource "kubernetes_secret" "velero_scaleway_credentials" {
  metadata {
    name      = "velero-scaleway-credentials"
    namespace = kubernetes_namespace.velero.metadata[0].name
  }

  data = {
    # Matches gitops repo's former velero/secret ExternalSecret template
    # exactly (single "cloud" key, AWS shared-config/INI format
    # velero-plugin-for-aws reads via credentials.existingSecret).
    cloud = <<-EOT
      [default]
      aws_access_key_id=${var.core_storage.velero_workload_access_key}
      aws_secret_access_key=${var.core_storage.velero_workload_secret_key}
    EOT
  }
}

# scaleway-dns-credentials / external-dns-scaleway-credentials: unlike the
# four above, this DOESN'T remove ESO from the picture -- gitops repo's
# services/platform/cert-manager/webhook-secret and services/platform/
# external-dns/secret ExternalSecrets are still deployed (platform-apps/
# values-secrets.yaml wave 2), just switched from creationPolicy: Owner to Merge
# (2026-08-25), so they self-heal these Secrets' keys against OpenBao
# instead of owning/creating them outright. This root bootstraps the
# Secrets directly so cert-manager-webhook-scaleway/external-dns's pods
# aren't blocked on ESO's first sync during cluster bring-up -- confirmed
# live: cert-manager-webhook-scaleway's pod stuck on `secret
# "scaleway-dns-credentials" not found` while ESO was still catching up,
# contributing to module.wait_networking_healthy's slow convergence. Same
# Scaleway Domains/DNS credential (05-dns/scaleway's external-dns
# identity) materialized into both namespaces, matching the two consumers'
# existing key names 1:1 so the ESO Merge above is a no-op once it runs.
resource "kubernetes_namespace" "cert_manager" {
  metadata {
    name = "cert-manager"
  }
  depends_on = [terraform_data.node_pool]
}

resource "kubernetes_namespace" "external_dns" {
  metadata {
    name = "external-dns"
  }
  depends_on = [terraform_data.node_pool]
}

resource "kubernetes_secret" "scaleway_dns_credentials" {
  metadata {
    name      = "scaleway-dns-credentials"
    namespace = kubernetes_namespace.cert_manager.metadata[0].name
  }

  data = {
    SCW_ACCESS_KEY = var.core_dns.access_key
    SCW_SECRET_KEY = var.core_dns.secret_key
  }

  # Unlike thanos/loki/tempo/velero's Secrets above, ESO's own ExternalSecret
  # (creationPolicy: Merge) keeps reconciling this exact object too -- it
  # adds its own tracking annotations/labels (argocd.argoproj.io/*,
  # reconcile.external-secrets.io/*) on every refresh. Without this,
  # `kubernetes_secret`'s full-metadata management would strip those on
  # every `terraform apply`, only for ESO to re-add them within its next
  # refreshInterval -- a slow, pointless fight over fields Terraform never
  # needs to own.
  lifecycle {
    ignore_changes = [metadata[0].annotations, metadata[0].labels]
  }
}

resource "kubernetes_secret" "external_dns_scaleway_credentials" {
  metadata {
    name      = "external-dns-scaleway-credentials"
    namespace = kubernetes_namespace.external_dns.metadata[0].name
  }

  data = {
    SCW_ACCESS_KEY = var.core_dns.access_key
    SCW_SECRET_KEY = var.core_dns.secret_key
  }

  # See kubernetes_secret.scaleway_dns_credentials above -- same ESO Merge
  # coexistence.
  lifecycle {
    ignore_changes = [metadata[0].annotations, metadata[0].labels]
  }
}

# ── Let's Encrypt staging CA trust (var.letsencrypt_staging, see that
# variable's own comment for the full "why") ─────────────────────────────
#
# Grafana ONLY: its own `tls_client_ca` OIDC setting (grafana-chart's
# values-letsencrypt-staging-ca.yaml) needs the cert mounted as a file, so a
# ConfigMap is unavoidable there. ArgoCD (argocd.tf's oidc.config.rootCA)
# and OpenBao (11-secrets/openbao/managed's vault_jwt_auth_backend.oidc
# oidc_discovery_ca_pem) both have a native per-provider inline-PEM CA
# override instead -- no ConfigMap, no volume, no init container, no pod
# change at all. An earlier version of this design used the same
# merge-CA-bundle init-container approach for all three (confirmed live
# 2026-08-27: OpenBao's own pod-level securityContext, runAsUser 100/
# runAsNonRoot, blocked `apk add` from writing its package DB --
# "Permission denied", Init:Error crash-loop) before this repo's own git
# history turned up the simpler, previously-proven mechanism (see
# argocd.tf's oidc.config comment and 11-secrets/openbao/managed's
# oidc_discovery_ca_pem comment for the historical precedent, commits
# 98f87ce/74e37e4).
#
# Non-secret, public information (a CA root certificate) -- a ConfigMap,
# not a Secret. One canonical copy vendored in this repo
# (../files/letsencrypt-staging-root-ca.pem, the ROOT per Let's Encrypt's own
# docs -- intermediates "are subject to change at any time and should not
# be pinned"). Lives one level up, at the 10-cluster/ domain root, not nested
# under this root specifically -- nothing about a CA cert is Scaleway-only,
# even though this root is the only consumer today (kind/ has no public,
# internet-facing TLS to trust). gitops's grafana-chart references this
# ConfigMap by name only -- it never carries its own copy.
#
# Shared with argocd.tf's oidc.config.rootCA -- one file read, used by both
# consumers of this cert.
locals {
  letsencrypt_staging_ca_pem = file("${path.module}/../../files/letsencrypt-staging-root-ca.pem")
}

# monitoring namespace is already Terraform-managed above
# (kubernetes_namespace.monitoring) for the same "must exist before
# ArgoCD's own sync writes into it" reason -- straightforward depends_on
# via the namespace reference itself, no chicken-and-egg here.
resource "kubernetes_config_map" "letsencrypt_staging_ca_monitoring" {
  count = var.letsencrypt_staging ? 1 : 0

  metadata {
    name      = "letsencrypt-staging-ca"
    namespace = kubernetes_namespace.monitoring.metadata[0].name
  }

  data = {
    "letsencrypt-staging-root-ca.pem" = local.letsencrypt_staging_ca_pem
  }
}
