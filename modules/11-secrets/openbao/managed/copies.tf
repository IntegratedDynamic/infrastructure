# Secrets that Terraform mints here (random, or read from the core's outputs),
# written once per namespace that reads them: a namespace reads only
# kv/apps/<its own name>/* (../secret-copies). The human-supplied ones moved to the
# SOPS catalog (../secrets); the removed blocks below hand them over.
#
# Additive: the objects at their old paths (apps/grafana/admin,
# apps/workspace-webhook/credentials, apps/authentik/oidc-clients) are still
# written by the resources in main.tf until gitops reads the new ones; see
# ../MIGRATION.md.

locals {
  copies = {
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
  }
}

module "copies" {
  source = "../secret-copies"

  secrets = local.copies
}

# The old address of the external-dns object, forgotten (not destroyed): the same
# KV object is written by the copy above, and a destroy of the old address would
# delete it (and the Workspace cannot delete kv/apps/*: 403). It is a `removed`
# and not a `moved` because a state can hold both addresses at once (it did, after
# a Workspace ran the code from before the copies existed): moved cannot merge two.
removed {
  from = vault_kv_secret_v2.external_dns_scaleway_dns_credentials
  lifecycle {
    destroy = false
  }
}

# Human-supplied values, now in the SOPS catalog (openbao/secrets, `mise run
# secret`). Forgotten, not destroyed: the objects stay where they are, so what
# still reads their old path keeps working. (The Workspace cannot delete kv/apps/*.)
removed {
  from = vault_kv_secret_v2.authentik_github
  lifecycle {
    destroy = false
  }
}

removed {
  from = vault_kv_secret_v2.service_claude_remote_credentials
  lifecycle {
    destroy = false
  }
}

removed {
  from = vault_kv_secret_v2.service_claude_worker_credentials
  lifecycle {
    destroy = false
  }
}

removed {
  from = vault_kv_secret_v2.workspace_events_slack
  lifecycle {
    destroy = false
  }
}

removed {
  from = vault_kv_secret_v2.kagent_openrouter
  lifecycle {
    destroy = false
  }
}

# secrets-sync: the GitHub App key and the extra secrets it pushes to GitHub are
# human-supplied and live in the SOPS catalog (github/eso-github-app-private-key,
# github/global, github/infrastructure). The tfvars object that delivered them to
# this Workspace has nothing left to carry. infrastructure-scaleway stays here
# (the core's Scaleway keys) without the human TEST_SCALEWAY it used to merge.

removed {
  from = vault_kv_secret_v2.secrets_sync_github_eso_private_key
  lifecycle {
    destroy = false
  }
}

removed {
  from = vault_kv_secret_v2.secrets_sync_github_global
  lifecycle {
    destroy = false
  }
}

removed {
  from = vault_kv_secret_v2.secrets_sync_github_repo
  lifecycle {
    destroy = false
  }
}

removed {
  from = vault_kv_secret_v2.crossplane_openbao_managed_tfvars
  lifecycle {
    destroy = false
  }
}

# The old, shared or misnamed objects the per-namespace copies above replaced
# (apps/authentik/oidc-clients, apps/grafana/admin, apps/workspace-webhook/credentials,
# apps/firefly/credentials). Forgotten, not destroyed (the Workspace cannot delete
# kv/apps/*): nothing reads them anymore, delete the objects as an admin.

removed {
  from = vault_kv_secret_v2.authentik_oidc_clients
  lifecycle {
    destroy = false
  }
}

removed {
  from = vault_kv_secret_v2.firefly_credentials
  lifecycle {
    destroy = false
  }
}

removed {
  from = vault_kv_secret_v2.workspace_webhook
  lifecycle {
    destroy = false
  }
}

removed {
  from = vault_kv_secret_v2.grafana_admin
  lifecycle {
    destroy = false
  }
}
