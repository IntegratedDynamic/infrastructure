# The secrets Terraform mints here (random, or read from the core's outputs),
# each written once, at kv/apps/<name>, and the read rights of every secret,
# these and the catalog's (../secrets), generated per consumer namespace.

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

  consumers = merge(local.catalog, { for name, s in local.secrets : name => s.consumers })

  # namespace => the secrets it is a consumer of.
  grants = {
    for ns in distinct(flatten(values(local.consumers))) :
    ns => sort([for name, namespaces in local.consumers : name if contains(namespaces, ns)])
  }

  # Namespaces that already log in with their own SecretStore (roles in main.tf).
  own_store = ["kagent", "service-claude-remote", "service-claude-worker"]

  # Read only by such namespaces: the cluster-wide `openbao` store is denied them.
  private_secrets = sort([
    for name, namespaces in local.consumers : name
    if alltrue([for ns in namespaces : contains(local.own_store, ns)])
  ])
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
  policy = join("\n", [for name in each.value : <<-EOT
    path "kv/data/apps/${name}" {
      capabilities = ["read"]
    }
    path "kv/metadata/apps/${name}" {
      capabilities = ["read"]
    }
  EOT
  ])
}

# For the per-namespace SecretStores to come: nothing logs in with these yet (the
# cluster-wide store still reads kv/apps/*, see ../MIGRATION.md).
resource "vault_kubernetes_auth_backend_role" "namespace" {
  for_each = { for ns, names in local.grants : ns => names if !contains(local.own_store, ns) }

  backend                          = "kubernetes"
  role_name                        = "ns-${each.key}"
  bound_service_account_names      = ["eso-${each.key}"]
  bound_service_account_namespaces = [each.key]
  token_policies                   = [vault_policy.namespace[each.key].name]
  token_ttl                        = 3600
}
