# Credentials for the cross-root Scaleway state reads below. Two genuinely
# different execution contexts apply this root, not a speculative one: an
# admin's machine (scw CLI configured, a repo-wide prerequisite already) and
# the in-cluster reconcile loop (Crossplane's opentofu.upbound.io/Workspace
# for this root — gitops repo services/platform/crossplane) that runs it on
# its own poll interval from inside the cluster, where there's no scw CLI
# and no local config — only SCW_ACCESS_KEY/SCW_SECRET_KEY landed as env
# vars from the apps/argo-workflows/scaleway-state-credentials KV object
# below. Env vars win when set; falling back to `scw config get` keeps the
# admin path exactly as it was.
#
# Plain `printf`, not `jq -n`: the only jq dependency this root had, and the
# provider-opentofu runtime image doesn't ship it (same gap hashicorp's
# terraform image had). Scaleway access/secret keys are `[A-Za-z0-9-]` only,
# so no JSON escaping is needed; `$(...)` already strips the trailing
# newline `scw config get` emits.
data "external" "scw_credentials" {
  program = ["sh", "-c", <<-EOT
    printf '{"access_key":"%s","secret_key":"%s"}' \
      "$${SCW_ACCESS_KEY:-$(scw config get access-key)}" \
      "$${SCW_SECRET_KEY:-$(scw config get secret-key)}"
  EOT
  ]
}

# Shared technical attributes for every cross-root Scaleway state read on
# this page — not "config" in the meaningful sense (they never vary), just
# the Scaleway S3-compatible endpoint mechanics repeated per data source
# otherwise. The actual config — which bucket/key, i.e. which root's state —
# is parametrized via variables.tf + env/, visible there instead of buried
# here.
locals {
  scaleway_state_backend = {
    region                      = "fr-par"
    access_key                  = data.external.scw_credentials.result.access_key
    secret_key                  = data.external.scw_credentials.result.secret_key
    skip_credentials_validation = true
    skip_region_validation      = true
    skip_requesting_account_id  = true
    skip_s3_checksum            = true
    use_path_style              = true
    endpoints = {
      s3 = "https://s3.fr-par.scw.cloud"
    }
  }
}

# --- KV v2: application/service secret data. Mounted manually 2026-07-20 (see
# gitops repo's PLAN-secrets-sync-github.md) — brought under Terraform here
# without changing its shape. The secret content itself is managed further
# down (kv/data/apps/* section).
resource "vault_mount" "kv" {
  path    = "kv"
  type    = "kv"
  options = { version = "2" }
}

# --- Kubernetes auth: lets in-cluster ServiceAccounts log in via their
# projected JWT. The mount itself, its config, and the "crossplane" role
# live in 11-secrets/openbao/bootstrap instead of here (infra#115
# follow-up, 2026-09-30, part 3) — see that root's own main.tf for the full
# "why": Crossplane's provider-opentofu Workspace is THIS root's own
# unattended applier, so if its trust anchor lived here too, it would need
# to already be applied to authenticate in order to apply it — the exact
# chicken-and-egg AppRole used to solve, just re-created with a different
# artifact. bootstrap/ breaks that loop the same way AppRole used to,
# applied once by a human (or root_token) instead. backend = "kubernetes"
# below is a literal string, not a resource reference, since that mount is
# a different root's resource now — same "reference an existing object by
# its stable name/path, not a cross-state Terraform reference" pattern this
# root already used for the AppRole identity before infra#115.
#
# openbao-snapshot/openbao — the raft snapshot agent bundled in the openbao
# Helm chart (gitops repo platform/scaleway/openbao.yml, snapshotAgent).
resource "vault_kubernetes_auth_backend_role" "snapshot" {
  backend                          = "kubernetes"
  role_name                        = "snapshot"
  bound_service_account_names      = ["openbao-snapshot"]
  bound_service_account_namespaces = ["openbao"]
  token_policies                   = [vault_policy.snapshot.name]
  token_ttl                        = 3600
}

# external-secrets/external-secrets — ESO's ClusterSecretStore
# (gitops repo services/platform/secrets-sync/config/templates/clustersecretstore.yaml).
# Briefly moved to this root as a kubernetes_manifest resource (2026-08-12),
# reverted same day: co-locating it with this role was tidier in the
# abstract, but needed a new `kubernetes` provider on a root that otherwise
# only talks to Vault, plus a cross-root terraform_remote_state read just
# for kubeconfig — real added complexity for a problem (GitOps wave
# ordering looking confusing) that a same-repo move already fixes just as
# well, with none of that. See the gitops repo commit for the actual fix
# and its own tradeoff note (secrets-sync isn't a perfectly clean home
# either — see that file's comment).
resource "vault_kubernetes_auth_backend_role" "external_secrets" {
  backend                          = "kubernetes"
  role_name                        = "external-secrets"
  bound_service_account_names      = ["external-secrets"]
  bound_service_account_namespaces = ["external-secrets"]
  token_policies                   = [vault_policy.eso_read.name, vault_policy.eso_generate.name]
  token_ttl                        = 3600
}

# Namespaced access for the service-claude-remote pod: its own SecretStore logs
# in with the ServiceAccount of its namespace and gets only the policy above.
resource "vault_kubernetes_auth_backend_role" "service_claude_remote" {
  backend                          = "kubernetes"
  role_name                        = "service-claude-remote"
  bound_service_account_names      = ["eso-service-claude-remote"]
  bound_service_account_namespaces = ["service-claude-remote"]
  token_policies                   = [vault_policy.service_claude_remote_read.name]
  token_ttl                        = 3600
}

# Namespaced access for the service-claude-worker event pipeline: its own
# SecretStore logs in with the ServiceAccount of its namespace and gets only
# the worker policy (webhook secret today, setup-token later).
# Namespaced access for the kagent PoC (#34): its own SecretStore logs in with the
# ServiceAccount of its namespace and reads only the OpenRouter key.
resource "vault_kubernetes_auth_backend_role" "kagent" {
  backend                          = "kubernetes"
  role_name                        = "kagent"
  bound_service_account_names      = ["eso-kagent"]
  bound_service_account_namespaces = ["kagent"]
  token_policies                   = [vault_policy.kagent_read.name]
  token_ttl                        = 3600
}

resource "vault_kubernetes_auth_backend_role" "service_claude_worker" {
  backend                          = "kubernetes"
  role_name                        = "service-claude-worker"
  bound_service_account_names      = ["eso-service-claude-worker"]
  bound_service_account_namespaces = ["service-claude-worker"]
  token_policies                   = [vault_policy.service_claude_worker_read.name]
  token_ttl                        = 3600
}

# --- OIDC auth: human login via authentik (14-sso/managed/oidc.tf, client
# `openbao`; was Dex). oidc_client_secret is Terraform-generated (see
# random_password.openbao_client_secret below) — it's an arbitrary shared
# secret between OpenBao and the IdP, nothing external constrains its value,
# and it is the SAME value the former Dex static client used (authentik's
# provider was created with it, delivered by the authentik-managed Workspace).
# The issuer is per application: .../application/o/<slug>/.
resource "vault_jwt_auth_backend" "oidc" {
  path               = "oidc"
  type               = "oidc"
  oidc_discovery_url = "https://sso.${var.domain}/application/o/openbao/"
  oidc_client_id     = "openbao"
  oidc_client_secret = random_password.openbao_client_secret.result
  default_role       = "admin"

  # var.letsencrypt_staging (see that variable's own comment): trusts the
  # Let's Encrypt staging root for this backend's own outbound OIDC
  # discovery call, entirely server-side -- no pod/volume/init-container
  # change needed, unlike a generic SSL_CERT_FILE override. chomp(): file()
  # has no trailing newline stripped, and a diff-forever loop results
  # without it (confirmed by this repo's own prior use of this exact field,
  # see git history).
  oidc_discovery_ca_pem = var.letsencrypt_staging ? chomp(file("${path.module}/files/letsencrypt-staging-root-ca.pem")) : null
}

resource "vault_jwt_auth_backend_role" "admin" {
  backend   = vault_jwt_auth_backend.oidc.path
  role_name = "admin"
  role_type = "oidc"

  user_claim   = "email"
  groups_claim = "groups"
  # `profile` is what carries the `groups` claim in authentik (no separate
  # `groups` scope there; an unknown scope is silently dropped).
  oidc_scopes       = ["profile", "email"]
  bound_claims_type = "string"
  bound_claims = {
    # The authentik group the GitHub `admin` team maps to (14-sso/managed).
    groups = "platform-admins"
  }
  allowed_redirect_uris = [
    "https://openbao.${var.domain}/ui/vault/auth/oidc/oidc/callback",
    "http://localhost:8250/oidc/callback",
  ]

  token_policies = [vault_policy.admin.name]
  token_ttl      = 3600
}

# Same backend, same authentik client (the `openbao` provider already lists
# http://localhost:8250/oidc/callback — the CLI/Terraform's own default
# local callback, confirmed present since before infra#115's AppRole
# removal, no new IdP config needed for this role) — but its OWN, narrower
# role rather than reusing `admin` above: `admin` grants full sys/* sudo
# (meant for a human doing anything via the UI), while this root's own
# `tofu apply` (version.tf's provider "vault", vault_auth_method = "oidc")
# only ever needs the same "terraform" policy AppRole used to grant before
# infra#115 removed it — reusing `admin` here would silently widen every
# routine apply's blast radius from "structure + kv/apps" to "everything,
# with sudo". token_policies references "terraform" by literal name, not a
# resource — that policy lives in 11-secrets/openbao/bootstrap now (see
# this file's own kubernetes-auth comment above for the full "why" it
# moved there), a different root/state.
resource "vault_jwt_auth_backend_role" "terraform_cli" {
  backend   = vault_jwt_auth_backend.oidc.path
  role_name = "terraform-cli"
  role_type = "oidc"

  user_claim        = "email"
  groups_claim      = "groups"
  oidc_scopes       = ["profile", "email"]
  bound_claims_type = "string"
  bound_claims = {
    groups = "platform-admins"
  }
  allowed_redirect_uris = [
    "https://openbao.${var.domain}/ui/vault/auth/oidc/oidc/callback",
    "http://localhost:8250/oidc/callback",
  ]

  token_policies = ["terraform"]
  token_ttl      = 3600
}

# --- Policies ---

# The claude-remote GitHub App credentials are readable ONLY by the
# service-claude-remote role below. The deny wins over the read of kv/apps/*
# above, so no ExternalSecret through the cluster-wide `openbao` store (any
# namespace, service-* included) can read them.
resource "vault_policy" "eso_read" {
  name = "eso-read"

  policy = <<-EOT
    path "kv/data/apps/*" {
      capabilities = ["read", "list"]
    }
    path "kv/metadata/apps/*" {
      capabilities = ["read", "list"]
    }
    path "kv/data/apps/service-claude-remote/credentials" {
      capabilities = ["deny"]
    }
    path "kv/metadata/apps/service-claude-remote/credentials" {
      capabilities = ["deny"]
    }
    path "kv/data/apps/service-claude-remote/grafana" {
      capabilities = ["deny"]
    }
    path "kv/metadata/apps/service-claude-remote/grafana" {
      capabilities = ["deny"]
    }
    path "kv/data/apps/service-claude-worker/credentials" {
      capabilities = ["deny"]
    }
    path "kv/metadata/apps/service-claude-worker/credentials" {
      capabilities = ["deny"]
    }
    path "kv/data/apps/kagent/openrouter" {
      capabilities = ["deny"]
    }
    path "kv/metadata/apps/kagent/openrouter" {
      capabilities = ["deny"]
    }
    path "kv/data/apps/service-claude-worker/claude" {
      capabilities = ["deny"]
    }
    path "kv/metadata/apps/service-claude-worker/claude" {
      capabilities = ["deny"]
    }
    path "kv/data/apps/service-claude-worker/webhook" {
      capabilities = ["deny"]
    }
    path "kv/metadata/apps/service-claude-worker/webhook" {
      capabilities = ["deny"]
    }
  EOT
}

# Reads the claude-worker webhook secret, and nothing else.
# Reads the OpenRouter key of the kagent PoC, and nothing else.
resource "vault_policy" "kagent_read" {
  name = "kagent-read"

  policy = <<-EOT
    path "kv/data/apps/kagent/openrouter" {
      capabilities = ["read"]
    }
    path "kv/metadata/apps/kagent/openrouter" {
      capabilities = ["read"]
    }
  EOT
}

resource "vault_policy" "service_claude_worker_read" {
  name = "service-claude-worker-read"

  policy = <<-EOT
    path "kv/data/apps/service-claude-worker/claude" {
      capabilities = ["read"]
    }
    path "kv/metadata/apps/service-claude-worker/claude" {
      capabilities = ["read"]
    }
    path "kv/data/apps/service-claude-worker/credentials" {
      capabilities = ["read"]
    }
    path "kv/metadata/apps/service-claude-worker/credentials" {
      capabilities = ["read"]
    }
    path "kv/data/apps/service-claude-worker/webhook" {
      capabilities = ["read"]
    }
    path "kv/metadata/apps/service-claude-worker/webhook" {
      capabilities = ["read"]
    }
  EOT
}

# Reads the claude-remote GitHub App credentials, and nothing else.
resource "vault_policy" "service_claude_remote_read" {
  name = "service-claude-remote-read"

  policy = <<-EOT
    path "kv/data/apps/service-claude-remote/credentials" {
      capabilities = ["read"]
    }
    path "kv/metadata/apps/service-claude-remote/credentials" {
      capabilities = ["read"]
    }
    path "kv/data/apps/service-claude-remote/grafana" {
      capabilities = ["read"]
    }
    path "kv/metadata/apps/service-claude-remote/grafana" {
      capabilities = ["read"]
    }
  EOT
}

# Internal vs external secrets (two lifecycles, one layout, kv/apps/<app>/...):
#  - kv/apps/<app>/credentials: EXTERNAL secrets -- someone must supply the
#    value (a Slack token, a GitHub App key...). Terraform owns them (a
#    sensitive variable -> vault_kv_secret_v2), and a human apply when one is
#    first introduced is the expected, unavoidable seed step.
#  - kv/apps/<app>/eso-generated: INTERNAL secrets -- nothing external is
#    needed, they are random strings. ESO generates them at the consumer
#    (Password generator + PushSecret, updatePolicy IfNotExists), so no
#    Terraform apply / Crossplane Workspace is ever on their critical path.
#    Terraform never declares an object with that name.
# Scope: ONLY these two paths -- ESO cannot touch anything under credentials
# or any other object. `+` is the single-segment wildcard, so one rule covers
# every app.
#
# NOT an ACL guarantee against overwrites: `update` is required on the data
# path too. ESO's Vault provider first stamps the object with custom metadata
# (managed-by) via PUT kv/metadata/..., which makes the object "exist", so its
# data write is an `update` -- a create-only rule 403s (seen live). Overwrites
# are prevented client-side by the PushSecret's `updatePolicy: IfNotExists`;
# KV v2 versioning keeps any earlier value recoverable.
#
# `read` (and `list` on metadata) MUST be repeated: Vault/OpenBao applies only
# the MOST SPECIFIC matching rule to a path and does not merge in the
# capabilities of broader rules, so these rules would otherwise shadow
# eso-read's `kv/data/apps/*` read for exactly these paths (seen live: 403 on
# GET of the object being created). The metadata path holds only
# custom_metadata/max versions, never secret values, and neither capability
# there can delete or destroy versions.
resource "vault_policy" "eso_generate" {
  name = "eso-generate"

  policy = <<-EOT
    path "kv/data/apps/+/eso-generated" {
      capabilities = ["create", "read", "update"]
    }
    path "kv/metadata/apps/+/eso-generated" {
      capabilities = ["read", "list", "create", "update"]
    }
  EOT
}

resource "vault_policy" "snapshot" {
  name = "snapshot"

  policy = <<-EOT
    path "sys/storage/raft/snapshot" {
      capabilities = ["read"]
    }
  EOT
}

# Human OIDC-login admin — full sudo, bound to the `admin` OIDC role above,
# gated on the platform-admins group via authentik.
resource "vault_policy" "admin" {
  name = "admin"

  policy = <<-EOT
    path "*" {
      capabilities = ["create", "read", "update", "delete", "list", "sudo"]
    }
  EOT
}

# --- kv/data/apps/*: secret content, not just structure. Uses plain
# data_json, not the write-only data_json_wo/data_json_wo_version pair this
# root used until 2026-08-20 (see infra issue #73): write-only never reads
# secret values back from Vault to diff them, so every content change needed
# a version bump too, by hand, on top of the value change itself — and a
# forgotten bump meant `apply` reported "no changes" while live OpenBao
# silently drifted from state (hit for real after a raft snapshot restore).
# data_json's plaintext-in-state tradeoff buys nothing here to offset that
# risk: every value below already originates from state either way
# (random_password.result, a var, or a terraform_remote_state output), so
# state already holds it in the clear regardless of which attribute writes
# it to Vault. data_json also means drift is now visible on `plan`, not just
# silently accepted.

data "terraform_remote_state" "dns_scaleway" {
  backend = "s3"
  config = merge(local.scaleway_state_backend, {
    bucket = var.dns_scaleway_state_bucket
    key    = var.dns_scaleway_state_key
  })
}

data "terraform_remote_state" "iam_workload_scaleway" {
  backend = "s3"
  config = merge(local.scaleway_state_backend, {
    bucket = var.iam_workload_state_bucket
    key    = var.iam_workload_state_key
  })
}

data "terraform_remote_state" "grafana_managed" {
  backend = "s3"
  config = merge(local.scaleway_state_backend, {
    bucket = var.grafana_managed_state_bucket
    key    = var.grafana_managed_state_key
  })
}

data "terraform_remote_state" "backup_scaleway" {
  backend = "s3"
  config = merge(local.scaleway_state_backend, {
    bucket = var.backup_scaleway_state_bucket
    key    = var.backup_scaleway_state_key
  })
}

# 04-vpn/wireguard-site-to-site's own state — read directly instead of a
# hand-copied local.auto.tfvars value, same as every other cross-root
# credential on this page (dns_scaleway/backup_scaleway above). Key is
# workspace_key_prefix/workspace/key
# from that root's version.tf — left unchanged by both the 04-network ->
# 04-vpn rename and the later wireguard -> wireguard-site-to-site rename
# (CLAUDE.md's "backend keys are decoupled from paths"), so this doesn't
# move if that domain gets renamed again.
data "terraform_remote_state" "wireguard" {
  backend = "s3"
  config = merge(local.scaleway_state_backend, {
    bucket = var.wireguard_state_bucket
    key    = var.wireguard_state_key
  })
}

# 04-vpn/wireguard-exit's own state — the second, unrelated WireGuard
# deployment (consumer-style exit node, not the site-to-site tunnel above).
# Same read-directly-via-remote-state pattern.
# 01-iam/bootstrap/scaleway's own state -- read for the github-ci identity's
# access_key/secret_key outputs (the CI application's own Scaleway API key,
# NOT a workload identity's). First cross-root read of this specific root
# from another root (no prior example) -- needed because
# secrets_sync_github_infrastructure_scaleway below was, until 2026-08-25,
# silently sourcing SCW_ACCESS_KEY/SCW_SECRET_KEY from
# data.terraform_remote_state.dns_scaleway's keys instead (05-dns/scaleway's
# external-dns
# identity -- DNS-only permissions). That bug was invisible as long as
# scaleway's own secrets-sync push stayed disabled (targets: [] in the
# gitops repo's values-scaleway.yaml); enabling it live-overwrote the
# `scaleway` GitHub environment's real SCW_ACCESS_KEY/SCW_SECRET_KEY with
# external-dns's DNS-only credentials, confirmed live 2026-08-25 (CI runs
# started failing with "insufficient permissions: read
# compute_private_networks" and Object Storage 403s -- external-dns can
# authenticate but can do neither).
data "terraform_remote_state" "iam_bootstrap_scaleway" {
  backend = "s3"
  config = merge(local.scaleway_state_backend, {
    bucket = var.iam_bootstrap_scaleway_state_bucket
    key    = var.iam_bootstrap_scaleway_state_key
  })
}

# 13-tailscale/bootstrap's own state -- read for the federated identity's
# client ID + audience, which .github/actions/debug-tailscale needs in CI.
# Neither is secret in the cryptographic sense (see that root's README), but
# secrets-sync (ESO PushSecret) can only write GitHub *secrets*, not
# variables -- so they ride the same OpenBao -> ESO -> GitHub path as every
# other CI input instead of a manual `gh variable set`. Read via remote
# state rather than a vault provider inside 13-tailscale itself: keeps that
# root free of any OpenBao/GitHub credential or network dependency.
data "terraform_remote_state" "tailscale_bootstrap" {
  backend = "s3"
  config = merge(local.scaleway_state_backend, {
    bucket = var.tailscale_bootstrap_state_bucket
    key    = var.tailscale_bootstrap_state_key
  })
}

# 00-foundation/scaleway's own state -- read for its access_keys/secret_keys
# outputs, the per-state-bucket dedicated identities (see that root's README,
# "Per-bucket identities"). Needed here specifically for
# access_keys["cluster_scaleway"]/secret_keys["cluster_scaleway"]: the
# identity scoped to CRUD on 10-cluster/scaleway's own state bucket, the
# correct credential for that root's CI backend auth -- unlike the general
# github-ci identity (01-iam/bootstrap/scaleway), which can read/write
# objects project-wide but was never granted delete, so it can create a lock
# but not release it (confirmed live 2026-08-25: DeleteObject 403 on lock
# release, plan/apply otherwise succeed).
data "terraform_remote_state" "foundation_scaleway" {
  backend = "s3"
  config = merge(local.scaleway_state_backend, {
    bucket = var.foundation_scaleway_state_bucket
    key    = var.foundation_scaleway_state_key
  })
}

data "terraform_remote_state" "wireguard_exit" {
  backend = "s3"
  config = merge(local.scaleway_state_backend, {
    bucket = var.wireguard_exit_state_bucket
    key    = var.wireguard_exit_state_key
  })
}

# --- Arbitrary client<->authentik shared secrets: nothing external constrains
# these values, so Terraform generates and owns them outright. Grafana,
# Crossview, OpenBao (its OIDC auth backend, below) and authentik itself all
# read the *same* value via kv/apps/authentik/oidc-clients, so a rotation here
# propagates to every consumer through their existing refresh cycle, no
# separate copies to sync.
# To rotate: `terraform apply -replace=random_password.<name>` — data_json
# picks up the new value on the next apply, no separate version bump needed.
# (ArgoCD, which also logs in through authentik, is a public PKCE client and
# has no secret. These were the Dex static clients' secrets until Dex was
# removed, infra issue #135: same values, so nothing rotated.)
resource "random_password" "grafana_client_secret" {
  length  = 32
  special = false
}

resource "random_password" "openbao_client_secret" {
  length  = 32
  special = false
}

resource "random_password" "crossview_client_secret" {
  length  = 32
  special = false
}

# Harbor's OIDC client (confidential: Harbor cannot do a public PKCE client).
resource "random_password" "harbor_client_secret" {
  length  = 32
  special = false
}

# Forgejo's OIDC client (confidential, same pattern as Harbor).
resource "random_password" "forgejo_client_secret" {
  length  = 32
  special = false
}

# Dex's kv/apps/dex/credentials object is no longer managed here (Dex was
# removed, infra issue #135), but Terraform must NOT delete it: the `terraform`
# policy (11-secrets/openbao/bootstrap) deliberately has no `delete` on
# kv/data/apps/*, so a plain removal fails with 403 permission denied (seen
# live). `destroy = false` just drops it from state. The object itself (it
# still holds Dex's old GitHub OAuth App credentials) is left for an admin to
# delete by hand: `bao kv metadata delete kv/apps/dex/credentials`.
removed {
  from = vault_kv_secret_v2.dex_credentials

  lifecycle {
    destroy = false
  }
}

# authentik's OIDC client secrets (kv/apps/authentik/oidc-clients): the secrets
# of the platform's own clients (Grafana, Crossview, OpenBao) shared between
# authentik (14-sso/managed/oidc.tf, delivered to the authentik-managed
# Workspace by one ExternalSecret) and each client's own ExternalSecret. The
# VALUES are the random_password resources above -- the very ones the Dex
# static clients used, so nothing rotates and no client needs a new secret --
# only their home moved off the Dex-named path. (ArgoCD has no entry: it is a
# public PKCE client.) Internal random strings that predate the
# eso-generated convention, so Terraform still owns them (see CLAUDE.md).
resource "vault_kv_secret_v2" "authentik_oidc_clients" {
  mount = vault_mount.kv.path
  name  = "apps/authentik/oidc-clients"

  data_json = jsonencode({
    "grafana-client-secret"   = random_password.grafana_client_secret.result
    "openbao-client-secret"   = random_password.openbao_client_secret.result
    "crossview-client-secret" = random_password.crossview_client_secret.result
    "harbor-client-secret"    = random_password.harbor_client_secret.result
    "forgejo-client-secret"   = random_password.forgejo_client_secret.result
  })
}

# Crossview's own local credentials (kv/apps/crossview/credentials). The
# upstream chart ships a publicly known admin/password local login; the
# gitops repo's crossview chart blanks that and takes these instead.
#  - session-secret: signs Crossview's session cookie. With the database
#    disabled (SSO-only mode) the cookie IS the user store, so rotating this
#    just logs everyone out -- no data loss.
#  - admin-*: local break-glass login, independent of the SSO.
resource "random_password" "crossview_session_secret" {
  length  = 48
  special = false
}

resource "random_password" "crossview_admin_password" {
  length  = 32
  special = false
}

resource "vault_kv_secret_v2" "crossview_credentials" {
  mount = vault_mount.kv.path
  name  = "apps/crossview/credentials"

  data_json = jsonencode({
    "session-secret" = random_password.crossview_session_secret.result
    "admin-username" = "admin"
    "admin-password" = random_password.crossview_admin_password.result
  })
}

# authentik's GitHub login source credentials (kv/apps/authentik/credentials):
# EXTERNAL secrets -- issued by GitHub, nothing can generate them -- so, unlike
# authentik's internal random secrets below, they are Terraform-owned. Values
# come from var.authentik_github_client_id/_secret (gitignored
# local.auto.tfvars of whoever applies by hand); the unattended Workspace
# applies this root with the placeholders, so later changes are ignored, same
# as workspace_events_slack. Push real values with:
#   tofu apply -replace=vault_kv_secret_v2.authentik_github
resource "vault_kv_secret_v2" "authentik_github" {
  mount = vault_mount.kv.path
  name  = "apps/authentik/credentials"

  data_json = jsonencode({
    "github-client-id"     = var.authentik_github_client_id
    "github-client-secret" = var.authentik_github_client_secret
  })

  lifecycle {
    ignore_changes = [data_json]
  }
}

# GitHub App credentials of the claude-remote pods (kv/apps/service-claude-remote/
# credentials), EXTERNAL: values come from var.service_claude_remote_github_app
# (see variables.tf). The ESO ExternalSecret of service-claude-remote reads them
# from the pod's namespace. Push real values with:
#   tofu apply -replace=vault_kv_secret_v2.service_claude_remote_credentials
resource "vault_kv_secret_v2" "service_claude_remote_credentials" {
  mount = vault_mount.kv.path
  name  = "apps/service-claude-remote/credentials"

  data_json = jsonencode(var.service_claude_remote_github_app)

  lifecycle {
    ignore_changes = [data_json]
  }
}

# GitHub App credentials of the claude-worker Jobs (kv/apps/service-claude-worker/credentials),
# EXTERNAL: values come from var.service_claude_worker_github_app (see variables.tf).
resource "vault_kv_secret_v2" "service_claude_worker_credentials" {
  mount = vault_mount.kv.path
  name  = "apps/service-claude-worker/credentials"

  data_json = jsonencode(var.service_claude_worker_github_app)

  lifecycle {
    ignore_changes = [data_json]
  }
}

# Shared secret of the GitHub webhook of service-claude-worker (kv/apps/service-claude-worker/webhook),
# INTERNAL: generated here, never shown. The Argo Events EventSource verifies
# GitHub's X-Hub-Signature-256 with it. Set the same value in the GitHub webhook
# config (see the service-claude-worker README). To rotate:
#   tofu apply -replace=random_password.service_claude_worker_webhook
# then update the GitHub webhook secret to match.
resource "random_password" "service_claude_worker_webhook" {
  length  = 48
  special = false
}

resource "vault_kv_secret_v2" "service_claude_worker_webhook" {
  mount = vault_mount.kv.path
  name  = "apps/service-claude-worker/webhook"

  data_json = jsonencode({
    "webhook-secret" = random_password.service_claude_worker_webhook.result
  })
}

# Grafana Viewer token of the claude-remote pods (kv/apps/service-claude-remote/grafana),
# the Grafana MCP server's API key. The token comes from 12-monitoring/grafana/managed's
# state, so it follows a rotation on the next apply here. The URL is the in-cluster
# Grafana Service.
resource "vault_kv_secret_v2" "service_claude_remote_grafana" {
  mount = vault_mount.kv.path
  name  = "apps/service-claude-remote/grafana"

  data_json = jsonencode({
    "grafana-token" = data.terraform_remote_state.grafana_managed.outputs.mcp_pods_token
    "grafana-url"   = "http://grafana.monitoring.svc.cluster.local"
  })
}

# authentik's secrets are NOT declared here: they are purely internal random
# strings, so they are generated in-cluster by ESO (Password generator +
# PushSecret, gitops repo services/platform/authentik/secret) into
# kv/apps/authentik/eso-generated -- see vault_policy.eso_generate below and
# the "internal vs external secrets" note on it.

# Firefly III (kv/apps/firefly/credentials), consumed by the personal
# homelab-apps repo's firefly-iii chart via ExternalSecret.
#  - app-key: Laravel APP_KEY, exactly 32 chars. Do NOT rotate casually:
#    Firefly encrypts stored data with it, a new key makes it unreadable.
#  - db-password: the PostgreSQL password of the in-namespace firefly-db.
resource "random_password" "firefly_app_key" {
  length  = 32
  special = false
}

resource "random_password" "firefly_db_password" {
  length  = 32
  special = false
}

resource "vault_kv_secret_v2" "firefly_credentials" {
  mount = vault_mount.kv.path
  name  = "apps/firefly/credentials"

  data_json = jsonencode({
    "app-key"     = random_password.firefly_app_key.result
    "db-password" = random_password.firefly_db_password.result
  })
}

# GitHub push-webhook HMAC secret (kv/apps/workspace-webhook/credentials).
# The workspace-webhook relay (gitops services/platform/crossplane/webhook)
# verifies X-Hub-Signature-256 with it, then annotates the Crossplane
# Workspaces so a push to this repo reconciles them immediately instead of
# waiting for provider-opentofu's poll. The same value is pasted ONCE into the
# GitHub repo webhook's "Secret" field (`tofu output -raw workspace_webhook_secret`).
# To rotate: `-replace=random_password.workspace_webhook_secret`, then update
# the GitHub webhook secret too.
resource "random_password" "workspace_webhook_secret" {
  length  = 48
  special = false
}

resource "vault_kv_secret_v2" "workspace_webhook" {
  mount = vault_mount.kv.path
  name  = "apps/workspace-webhook/credentials"

  data_json = jsonencode({
    "hmac-secret" = random_password.workspace_webhook_secret.result
  })
}

# Slack bot token (xoxb-..., scope chat:write) for the workspace-events Sensor's
# Slack notification on a push. Issued by Slack, so it can't be generated: the
# value comes from var.slack_event_bot_token, set in the gitignored
# local.auto.tfvars of whoever applies this root by hand. The unattended Crossplane
# Workspace applies the same root WITHOUT it (placeholder default), and its
# reconciles -- now triggered by every push -- must never revert the real token:
# hence ignore_changes. A fresh cluster gets the path with the placeholder; push
# the real token with a local
#   tofu apply -replace=vault_kv_secret_v2.workspace_events_slack
resource "vault_kv_secret_v2" "workspace_events_slack" {
  mount = vault_mount.kv.path
  name  = "apps/workspace-events/slack"

  data_json = jsonencode({
    token = var.slack_event_bot_token
  })

  lifecycle {
    ignore_changes = [data_json]
  }
}

# admin-password is arbitrary (previously openssl rand, per gitops commit
# 97aec22) — Terraform generates and owns it outright, same as the Dex client
# secrets above. admin-user stays a hardcoded literal, not a secret at all.
resource "random_password" "grafana_admin_password" {
  length  = 32
  special = false
}

resource "vault_kv_secret_v2" "grafana_admin" {
  mount = vault_mount.kv.path
  name  = "apps/grafana/admin"

  data_json = jsonencode({
    "admin-user"     = "admin"
    "admin-password" = random_password.grafana_admin_password.result
  })
  # Confirmed live 2026-08-14 that a cluster rebuild restored OpenBao from a
  # raft snapshot holding a stale admin-password — plain data_json now
  # re-diffs and re-writes on the next apply automatically instead of
  # needing a manual version bump (see the write-only postmortem in the
  # top-of-file comment). Still requires a Grafana pod restart afterward:
  # it only applies GF_SECURITY_ADMIN_PASSWORD at admin-user creation
  # (fresh/ephemeral DB), not on every boot against an already-existing
  # admin user.
}

# SCW_ACCESS_KEY/SCW_SECRET_KEY sourced straight from infra's own IAM root
# (01-iam/workload/scaleway) instead of a hand-copied variable — closes the "seed
# pending, no automated push yet" gap that root's own outputs.tf flags.
resource "vault_kv_secret_v2" "external_dns_scaleway_dns_credentials" {
  mount = vault_mount.kv.path
  name  = "apps/external-dns/scaleway-dns-credentials"

  data_json = jsonencode({
    SCW_ACCESS_KEY = data.terraform_remote_state.dns_scaleway.outputs.access_key
    SCW_SECRET_KEY = data.terraform_remote_state.dns_scaleway.outputs.secret_key
  })
}

resource "vault_kv_secret_v2" "secrets_sync_github_eso_private_key" {
  mount = vault_mount.kv.path
  name  = "apps/secrets-sync/github/eso-github-app-private-key"

  data_json = jsonencode(var.secrets_sync_github_eso_private_key)
}

# --- GitHub secrets-sync content, scoped explicitly by org/repo/repo+env
# (see variable "secrets_sync_github") instead of one flat KV path string per
# target — the repo/environment relationship is a map key here, not baked
# into a path segment nobody's forced to keep in sync with the actual repo
# name. Mirrors gitops's apps/secrets-sync/values.yaml `targets` shape.

resource "vault_kv_secret_v2" "secrets_sync_github_global" {
  mount = vault_mount.kv.path
  name  = "apps/secrets-sync/github/global"

  data_json = jsonencode(var.secrets_sync_github.global)
}

# One object per repo that has repo-wide (no environment) secrets.
resource "vault_kv_secret_v2" "secrets_sync_github_repo" {
  # for_each can't be derived from a sensitive value (Terraform can't tell
  # the *keys* apart from the *values* it's tainting) — nonsensitive() here
  # is scoped to just the repo names, never the actual secret content, which
  # stays properly sensitive-tracked in data_json below.
  for_each = nonsensitive({
    for repo, cfg in var.secrets_sync_github.repos : repo => true
    if length(cfg.secrets) > 0
  })

  mount = vault_mount.kv.path
  name  = "apps/secrets-sync/github/${each.key}"

  data_json = jsonencode(var.secrets_sync_github.repos[each.key].secrets)
}

# The only repo+environment target today. Written as a plain resource, not a
# for_each over var.secrets_sync_github.repos.*.environments — there's one
# member, and it needs a special-cased merge (SCW_ACCESS_KEY/SCW_SECRET_KEY
# from infra's own 01-iam/workload/scaleway state, WG_CI_PRIVATE_KEY from
# 04-vpn/wireguard's state — see data.terraform_remote_state.wireguard above).
# A generic for_each here would just be a single case with a fake abstraction
# wrapped around it. Revisit if/when a second repo+environment target with no
# remote-state merge shows up.
resource "vault_kv_secret_v2" "secrets_sync_github_infrastructure_scaleway" {
  mount = vault_mount.kv.path
  name  = "apps/secrets-sync/github/infrastructure-scaleway"

  data_json = jsonencode(merge(
    var.secrets_sync_github.repos["infrastructure"].environments["scaleway"],
    {
      # github-ci's own key (01-iam/bootstrap/scaleway) -- NOT
      # dns_scaleway.outputs.access_key/secret_key, which is
      # 05-dns/scaleway's external-dns identity (DNS-only). See the
      # data.terraform_remote_state.iam_bootstrap_scaleway comment above.
      SCW_ACCESS_KEY = data.terraform_remote_state.iam_bootstrap_scaleway.outputs.access_key
      SCW_SECRET_KEY = data.terraform_remote_state.iam_bootstrap_scaleway.outputs.secret_key
      # CI's own WireGuard peer key — brings up the tunnel to OpenBao
      # before CI's own `terraform plan/apply` on
      # 11-secrets/openbao/{bootstrap,managed}. Read straight from
      # 04-vpn/wireguard's state, no local.auto.tfvars copy-paste — same
      # as SCW_ACCESS_KEY/SCW_SECRET_KEY above.
      WG_CI_PRIVATE_KEY = data.terraform_remote_state.wireguard.outputs.peer_private_keys["ci-github-actions"]

      # 10-cluster/scaleway's CI backend auth (state R/W + lock release) --
      # the state bucket's own dedicated identity, not github-ci. See the
      # data.terraform_remote_state.foundation_scaleway comment above for why
      # github-ci's key doesn't work here.
      SCALEWAY_STATE_ACCESS_KEY = data.terraform_remote_state.foundation_scaleway.outputs.access_keys["cluster_scaleway"]
      SCALEWAY_STATE_SECRET_KEY = data.terraform_remote_state.foundation_scaleway.outputs.secret_keys["cluster_scaleway"]

      # .github/actions/debug-tailscale's OIDC federation inputs, from
      # 13-tailscale/bootstrap's state (see its data source above).
      TS_OAUTH_CLIENT_ID = data.terraform_remote_state.tailscale_bootstrap.outputs.federated_identities["ci_debug"].client_id
      TS_AUDIENCE        = data.terraform_remote_state.tailscale_bootstrap.outputs.federated_identities["ci_debug"].audience
    }
  ))
}

# apps/wireguard/server-key — the tunnel server's own key, read back out by
# the gitops repo's services/platform/wireguard/init (ExternalSecret, same
# pattern as every other app's init chart). Its own object, not merged into
# anything else: nothing but that one ExternalSecret ever reads it. Read
# straight from 04-vpn/wireguard's state, no local.auto.tfvars copy-paste.
resource "vault_kv_secret_v2" "wireguard_server_key" {
  mount = vault_mount.kv.path
  name  = "apps/wireguard/server-key"

  data_json = jsonencode({
    "private-key" = data.terraform_remote_state.wireguard.outputs.server_private_key
  })
}

# apps/wireguard/peers — not actually secret (public keys + overlay
# addresses), but routed through the exact same OpenBao -> ESO pipe as
# everything else that crosses from this repo into the gitops repo, rather
# than hardcoded into that repo's values-scaleway.yaml. name -> {publicKey,
# allowedIPs}, matching the shape the gitops repo's services/platform/
# wireguard/config chart expects for its peer allowlist.
resource "vault_kv_secret_v2" "wireguard_peers" {
  mount = vault_mount.kv.path
  name  = "apps/wireguard/peers"

  data_json = jsonencode({
    for name, key in data.terraform_remote_state.wireguard.outputs.peer_public_keys :
    name => {
      publicKey  = key
      allowedIPs = data.terraform_remote_state.wireguard.outputs.peer_addresses[name]
    }
  })
  # Confirmed live 2026-08-10 that a cluster rebuild restored OpenBao from an
  # hourly raft snapshot taken *before* this object was first written —
  # plain data_json now re-diffs and re-writes on the next apply
  # automatically instead of needing a manual version bump (see the
  # write-only postmortem in the top-of-file comment).
}

# apps/wireguard/confs — full rendered wg-quick config per peer (server
# key + AllowedIPs + Endpoint already baked in), sensitive. Deliberately
# NOT synced into the cluster by anything (no ESO ExternalSecret reads
# this) — the only consumer is a human fetching their own config from
# OpenBao's UI/API directly, without needing local Terraform state access
# (recovering onto a new machine, etc.). Same admin-policy trust boundary
# already covers wireguard_server_key/CI's key above — any OpenBao admin
# can already read those, this is no wider a surface than what already
# exists; it just makes retrieval self-service instead of requiring this
# repo's state.
resource "vault_kv_secret_v2" "wireguard_confs" {
  mount = vault_mount.kv.path
  name  = "apps/wireguard/confs"

  data_json = jsonencode(data.terraform_remote_state.wireguard.outputs.peer_confs)
}

# apps/wireguard-exit/{server-key,peers,confs} — same three-object shape as
# apps/wireguard/* above, for the separate exit-node deployment
# (04-vpn/wireguard-exit). Read straight from that root's own state
# (data.terraform_remote_state.wireguard_exit above), no local.auto.tfvars
# copy-paste.
resource "vault_kv_secret_v2" "wireguard_exit_server_key" {
  mount = vault_mount.kv.path
  name  = "apps/wireguard-exit/server-key"

  data_json = jsonencode({
    "private-key" = data.terraform_remote_state.wireguard_exit.outputs.server_private_key
  })
}

resource "vault_kv_secret_v2" "wireguard_exit_peers" {
  mount = vault_mount.kv.path
  name  = "apps/wireguard-exit/peers"

  data_json = jsonencode({
    for name, key in data.terraform_remote_state.wireguard_exit.outputs.peer_public_keys :
    name => {
      publicKey  = key
      allowedIPs = data.terraform_remote_state.wireguard_exit.outputs.peer_addresses[name]
    }
  })
}

# Same "self-service retrieval without needing this repo's state" rationale
# as apps/wireguard/confs above — deliberately not synced into the cluster
# by anything.
resource "vault_kv_secret_v2" "wireguard_exit_confs" {
  mount = vault_mount.kv.path
  name  = "apps/wireguard-exit/confs"

  data_json = jsonencode(data.terraform_remote_state.wireguard_exit.outputs.peer_confs)
}

# apps/velero/scaleway-s3-credentials — Velero's Object Storage credentials
# (gitops repo apps/velero-init, platform/scaleway/velero.yml). A SEPARATE IAM
# key AND bucket from scaleway-s3-credentials (OpenBao's own snapshot agent):
# originally this reused OpenBao's key/bucket, but confirmed live (2026-07-28)
# that OpenBao's snapshot script does a flat `s3cmd ls` on the bucket root for
# its own retention cleanup and chokes on any object/prefix it doesn't own —
# Velero writing into that same bucket broke every subsequent OpenBao
# snapshot job. See 03-storage/scaleway/main.tf's scaleway_object_bucket.velero
# and iam.tf's scaleway_iam_application.velero.
resource "vault_kv_secret_v2" "velero_scaleway_s3_credentials" {
  mount = vault_mount.kv.path
  name  = "apps/velero/scaleway-s3-credentials"

  data_json = jsonencode({
    SCW_ACCESS_KEY = data.terraform_remote_state.backup_scaleway.outputs.velero_workload_access_key
    SCW_SECRET_KEY = data.terraform_remote_state.backup_scaleway.outputs.velero_workload_secret_key
  })
}

# apps/monitoring/thanos-scaleway-s3-credentials — the Prometheus Thanos
# sidecar's Object Storage credentials (gitops repo
# services/platform/monitoring/thanos-secret), reshaped there into Thanos's
# own objstore.yaml format. Separate bucket + IAM key from backup/velero
# (03-storage/scaleway/env/*.tfvars' thanos entry, 1-day retention) — same
# "one bucket, one identity, per consumer, never shared" contract
# (03-storage/README.md) as every other tool bucket in this root.
resource "vault_kv_secret_v2" "thanos_scaleway_s3_credentials" {
  mount = vault_mount.kv.path
  name  = "apps/monitoring/thanos-scaleway-s3-credentials"

  data_json = jsonencode({
    SCW_ACCESS_KEY = data.terraform_remote_state.backup_scaleway.outputs.thanos_workload_access_key
    SCW_SECRET_KEY = data.terraform_remote_state.backup_scaleway.outputs.thanos_workload_secret_key
  })
}

# apps/monitoring/loki-scaleway-s3-credentials — Loki's own Object Storage
# credentials (gitops repo services/platform/monitoring/loki-secret),
# reshaped there into whatever Loki's S3 client expects. Separate bucket +
# IAM key from every other tool bucket (03-storage/scaleway/env/*.tfvars'
# loki entry) — same "one bucket, one identity, per consumer, never shared"
# contract (03-storage/README.md) as thanos above.
resource "vault_kv_secret_v2" "loki_scaleway_s3_credentials" {
  mount = vault_mount.kv.path
  name  = "apps/monitoring/loki-scaleway-s3-credentials"

  data_json = jsonencode({
    SCW_ACCESS_KEY = data.terraform_remote_state.backup_scaleway.outputs.loki_workload_access_key
    SCW_SECRET_KEY = data.terraform_remote_state.backup_scaleway.outputs.loki_workload_secret_key
  })
}

# apps/harbor/scaleway-s3-credentials — Harbor's own Object Storage credentials
# for image blobs (gitops repo services/platform/harbor). Separate bucket + IAM
# key from every other tool bucket (03-storage/scaleway/env/*.tfvars' harbor
# entry), same "one bucket, one identity, per consumer, never shared" contract.
resource "vault_kv_secret_v2" "harbor_scaleway_s3_credentials" {
  mount = vault_mount.kv.path
  name  = "apps/harbor/scaleway-s3-credentials"

  data_json = jsonencode({
    SCW_ACCESS_KEY = data.terraform_remote_state.backup_scaleway.outputs.harbor_workload_access_key
    SCW_SECRET_KEY = data.terraform_remote_state.backup_scaleway.outputs.harbor_workload_secret_key
  })
}

# apps/monitoring/tempo-scaleway-s3-credentials — Tempo's own Object Storage
# credentials (gitops repo services/platform/monitoring/tempo-secret). Same
# contract as loki above: separate bucket + IAM key
# (03-storage/scaleway/env/*.tfvars' tempo entry), never shared.
resource "vault_kv_secret_v2" "tempo_scaleway_s3_credentials" {
  mount = vault_mount.kv.path
  name  = "apps/monitoring/tempo-scaleway-s3-credentials"

  data_json = jsonencode({
    SCW_ACCESS_KEY = data.terraform_remote_state.backup_scaleway.outputs.tempo_workload_access_key
    SCW_SECRET_KEY = data.terraform_remote_state.backup_scaleway.outputs.tempo_workload_secret_key
  })
}

# apps/argo-workflows/scaleway-log-archive-credentials — the Argo Workflows
# controller's own object-storage credentials for archiving container logs
# (artifactRepository.archiveLogs, gitops repo services/platform/argo-
# workflows/chart values-scaleway.yaml). Separate bucket + IAM key from every
# other tool bucket (03-storage/scaleway/env/*.tfvars' argo_workflows_logs
# entry) — same "one bucket, one identity, per consumer, never shared"
# contract (03-storage/README.md) as thanos/loki/tempo above.
resource "vault_kv_secret_v2" "argo_workflows_logs_scaleway_s3_credentials" {
  mount = vault_mount.kv.path
  name  = "apps/argo-workflows/scaleway-log-archive-credentials"

  data_json = jsonencode({
    SCW_ACCESS_KEY = data.terraform_remote_state.backup_scaleway.outputs.argo_workflows_logs_workload_access_key
    SCW_SECRET_KEY = data.terraform_remote_state.backup_scaleway.outputs.argo_workflows_logs_workload_secret_key
  })
}

# State credentials of the Crossplane Workspaces (gitops repo
# services/platform/crossplane/config): their own `backend "s3"` and the
# cross-root terraform_remote_state reads. A dedicated workload identity
# (01-iam/workload/scaleway's "crossplane-state"), not one of
# 00-foundation/scaleway's state-bucket identities reused — this credential
# leaves the admin's own machine and lands on the cluster, unlike every other
# cross-root read on this page. The path still says argo-workflows, for which
# it was first written: gitops reads it, and this root may not delete under
# kv/apps/, so moving it is a change of its own.
resource "vault_kv_secret_v2" "argo_workflows_scaleway_state_credentials" {
  mount = vault_mount.kv.path
  name  = "apps/argo-workflows/scaleway-state-credentials"

  data_json = jsonencode({
    SCW_ACCESS_KEY = data.terraform_remote_state.iam_workload_scaleway.outputs.access_keys["crossplane-state"]
    SCW_SECRET_KEY = data.terraform_remote_state.iam_workload_scaleway.outputs.secret_keys["crossplane-state"]
  })
}

# apps/argo-workflows/openbao-managed-tfvars — a duplicate of the
# other required, no-default variables this root's own `terraform apply`
# needs (secrets_sync_github_eso_private_key, secrets_sync_github), so the CronWorkflow's unattended apply is the exact
# same apply an admin would run, not a narrower one. Deliberately a
# duplicate WRITE from the same var, in the same apply, not a read-back of
# the "real" objects above — Terraform has no way to read one resource's
# input back out of another resource's state, so this just writes the same
# admin-supplied value to a second path directly from the var. Keys are
# TF_VAR_*-prefixed and
# values JSON-encoded strings, not nested objects, so the gitops repo's
# shared terraform-apply WorkflowTemplate can just `envFrom: secretRef` this
# whole object straight into the container's environment (only this root's
# CronWorkflow instance references it — the others' extra-secret-name
# points at nothing, see that WorkflowTemplate's optional envFrom) — no
# per-key templating step needed, and Terraform's CLI accepts a
# JSON-encoded string for a map/object-typed variable either way.
resource "vault_kv_secret_v2" "argo_workflows_openbao_managed_tfvars" {
  mount = vault_mount.kv.path
  name  = "apps/argo-workflows/openbao-managed-tfvars"

  data_json = jsonencode({
    TF_VAR_secrets_sync_github_eso_private_key = jsonencode(var.secrets_sync_github_eso_private_key)
    TF_VAR_secrets_sync_github                 = jsonencode(var.secrets_sync_github)
  })
}
