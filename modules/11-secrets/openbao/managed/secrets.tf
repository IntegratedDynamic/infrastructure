# The secrets Terraform mints here (random, or read from the core's outputs),
# each written once, at kv/apps/<name>, and the rights on every secret (these,
# the catalog's (../secrets) and the ones of main.tf), generated per consumer
# namespace.

locals {
  secrets = {
    # Lent to two namespaces (it used to sit under the name of one of them).
    "scaleway-dns-credentials" = {
      consumers = ["external-dns", "cert-manager"]
      data = {
        SCW_ACCESS_KEY = data.terraform_remote_state.core.outputs.dns.access_key
        SCW_SECRET_KEY = data.terraform_remote_state.core.outputs.dns.secret_key
      }
    }

    "grafana-admin" = {
      consumers = ["monitoring", "crossplane-system"]
      data = {
        "admin-user"     = "admin"
        "admin-password" = random_password.grafana_admin_password.result
      }
    }

    "workspace-webhook" = {
      consumers = ["crossplane-system"]
      data      = { "hmac-secret" = random_password.workspace_webhook_secret.result }
    }

    # Firefly III runs in firefly-iii (its per-PR previews get their own namespace:
    # see ../MIGRATION.md, they cannot be listed here).
    "firefly-credentials" = {
      consumers = ["firefly-iii"]
      data = {
        "app-key"     = random_password.firefly_app_key.result
        "db-password" = random_password.firefly_db_password.result
      }
    }

    # authentik/oidc-clients put the five clients' secrets in one object, so each
    # app could read the other four. One secret per client, to the app that
    # uses it and to crossplane-system (the authentik-managed Workspace creates
    # the providers).
    "oidc-grafana" = {
      consumers = ["monitoring", "crossplane-system"]
      data      = { "client-secret" = random_password.grafana_client_secret.result }
    }
    "oidc-crossview" = {
      consumers = ["crossview", "crossplane-system"]
      data      = { "client-secret" = random_password.crossview_client_secret.result }
    }
    "oidc-harbor" = {
      consumers = ["harbor", "crossplane-system"]
      data      = { "client-secret" = random_password.harbor_client_secret.result }
    }
    "oidc-forgejo" = {
      consumers = ["forgejo", "crossplane-system"]
      data      = { "client-secret" = random_password.forgejo_client_secret.result }
    }
    "oidc-openbao" = {
      consumers = ["crossplane-system"]
      data      = { "client-secret" = random_password.openbao_client_secret.result }
    }

    # The `scaleway` GitHub environment of this repo (pushed by secrets-sync):
    # github-ci's key (NOT the dns identity: DNS only, pushing it to CI broke every
    # run), and the state identity of the cluster units for state R/W and lock
    # release (github-ci was never granted delete).
    "github/infrastructure-scaleway" = {
      consumers = ["secrets-sync"]
      data = {
        SCW_ACCESS_KEY            = data.terraform_remote_state.core.outputs.iam_ci_scaleway.access_key
        SCW_SECRET_KEY            = data.terraform_remote_state.core.outputs.iam_ci_scaleway.secret_key
        SCALEWAY_STATE_ACCESS_KEY = data.terraform_remote_state.core.outputs.state_buckets.access_keys["clusters"]
        SCALEWAY_STATE_SECRET_KEY = data.terraform_remote_state.core.outputs.state_buckets.secret_keys["clusters"]
      }
    }
  }

  # Names and consumers are in clear in the SOPS file; the values stay encrypted
  # and are never read here.
  catalog = {
    for name, s in yamldecode(file("${path.module}/../../../../live/core/main/openbao-secrets/secrets.sops.yaml")) :
    name => s.consumers if name != "sops"
  }

  # The secrets that are objects of their own: declared one by one in main.tf, or
  # generated in the cluster (eso-generated). A reader missing here gets a 403.
  # The Velero, Thanos, Loki and Tempo credentials have no reader in the cluster
  # (their Kubernetes Secrets are written by 10-cluster/scaleway), so no entry.
  other_consumers = {
    "authentik/eso-generated"               = ["authentik", "crossplane-system"]
    "crossplane/scaleway-state-credentials" = ["crossplane-system"]
    "crossview/credentials"                 = ["crossview"]
    "harbor/eso-generated"                  = ["harbor"]
    "harbor/scaleway-s3-credentials"        = ["harbor"]
    "service-claude-remote/eso-generated"   = ["service-claude-remote", "crossplane-system"]
    "service-claude-remote/grafana"         = ["service-claude-remote"]
    "service-claude-worker/webhook"         = ["service-claude-worker"]
  }

  # The namespace that generates each of these and writes it back (PushSecret).
  # Every other consumer only reads.
  writers = {
    "authentik/eso-generated"             = "authentik"
    "harbor/eso-generated"                = "harbor"
    "service-claude-remote/eso-generated" = "service-claude-remote"
  }

  consumers = merge(
    local.catalog,
    { for name, s in local.secrets : name => s.consumers },
    local.other_consumers,
  )

  # namespace => the secrets it is a consumer of.
  grants = {
    for ns in distinct(flatten(values(local.consumers))) :
    ns => sort([for name, namespaces in local.consumers : name if contains(namespaces, ns)])
  }
}

resource "vault_kv_secret_v2" "secret" {
  for_each = toset(keys(local.secrets))

  mount     = vault_mount.kv.path
  name      = "apps/${each.key}"
  data_json = jsonencode(local.secrets[each.key].data)

  # Removing a secret from the code removes it from OpenBao, history included.
  delete_all_versions = true

  lifecycle {
    precondition {
      condition     = !contains(keys(local.catalog), each.key)
      error_message = "This name is also in the SOPS catalog: both would write kv/apps/<name>."
    }
  }
}

resource "vault_policy" "namespace" {
  for_each = local.grants

  name = "ns-${each.key}"
  # One stanza per path: OpenBao applies the most specific rule only, so a
  # writer's read has to be in the same stanza as its write. `update` cannot be
  # dropped for writers (ESO stamps metadata first, which makes the data write an
  # update); overwrites are prevented by the PushSecret's `IfNotExists`.
  policy = join("\n", [for name in each.value : <<-EOT
    path "kv/data/apps/${name}" {
      capabilities = ${jsonencode(lookup(local.writers, name, "") == each.key ? ["create", "read", "update"] : ["read"])}
    }
    path "kv/metadata/apps/${name}" {
      capabilities = ${jsonencode(lookup(local.writers, name, "") == each.key ? ["create", "read", "update", "list"] : ["read"])}
    }
  EOT
  ])
}

# --- How a namespace logs in. The cluster-wide ClusterSecretStore `openbao`
# (gitops secrets-sync) has no ServiceAccount of its own: for each
# ExternalSecret or PushSecret, ESO logs in as the `default` ServiceAccount of
# THAT object's namespace. Any namespace may log in, and gets nothing from the
# role itself: the rights come from the identity entity declared below for each
# consumer namespace. Nothing to create in the namespaces, which ArgoCD makes on
# the fly: `default` is there as soon as they are.
#
# The alias is the ServiceAccount's name, not its UID, so that it can be declared
# before the namespace exists and survives a cluster rebuild. The trade-off:
# whoever can create a namespace named like a consumer gets that consumer's
# rights, and so does any pod holding a `default` token in it.
resource "vault_kubernetes_auth_backend_role" "apps" {
  backend                          = "kubernetes"
  role_name                        = "apps"
  bound_service_account_names      = ["default"]
  bound_service_account_namespaces = ["*"]
  alias_name_source                = "serviceaccount_name"
  token_ttl                        = 3600
}

# The mount is 11-secrets/openbao/bootstrap's resource: only its accessor is
# needed here.
data "vault_auth_backend" "kubernetes" {
  path = "kubernetes"
}

resource "vault_identity_entity" "namespace" {
  for_each = local.grants

  name     = "ns-${each.key}"
  policies = [vault_policy.namespace[each.key].name]
}

resource "vault_identity_entity_alias" "namespace" {
  for_each = local.grants

  name           = "${each.key}/default"
  mount_accessor = data.vault_auth_backend.kubernetes.accessor
  canonical_id   = vault_identity_entity.namespace[each.key].id
}
