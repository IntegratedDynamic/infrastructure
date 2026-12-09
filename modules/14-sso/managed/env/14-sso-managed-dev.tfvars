# Names the OpenTofu workspace ("14-sso-managed-dev") and carries this
# workspace's non-secret configuration -- the SSO structure as code. The API
# token is a secret and arrives as TF_VAR_authentik_token, never here.

domain = "staging.scalepack.fr"

# Structure only: who is IN these groups is decided in authentik's UI.
groups = {
  # is_superuser: members administer authentik itself (users, groups,
  # invitations). The GitHub team `admin` maps to this group (below), so that
  # team is who runs the identity provider.
  "platform-admins" = { is_superuser = true }
  "platform-users"  = {}
  # Guests: the demo app and nothing else.
  "demo" = {}
}

# Groups someone can be invited into by link (invitations.tf). Any other group is
# assigned by an admin in authentik's UI.
invitation_groups = ["demo"]

# Applications behind authentik's forward-auth. `groups` decides both who may
# launch the app and whose "My applications" page shows its tile.
applications = {
  demo = {
    name        = "Demo"
    host_prefix = "demo"
    groups      = ["platform-admins", "platform-users", "demo"]
    section     = "Products"
  }

  # Forgejo's web UI (git.<domain>). Forward-auth only: the OIDC login is the
  # separate `forgejo` client below. Git over HTTP and the API are exempt in the
  # gitops chart (charts/sso-guard, templates/httproute-machine.yaml).
  git = {
    # Not "Forgejo": authentik provider names are unique, and the OIDC client
    # `forgejo` above already has that name.
    name        = "Forgejo (web)"
    host_prefix = "git"
    groups      = ["platform-users", "platform-admins"]
    section     = "Platform"
  }

  # Harbor's web UI (harbor.<domain>): forward-auth only, the OIDC login is the
  # `harbor` client. Docker's registry API and Harbor's API are exempt in the gitops
  # chart (harbor/gateway, templates/httproute-machine.yaml).
  # Names are unique across providers in authentik: "Harbor" is the OIDC client.
  harbor-web = {
    name        = "Harbor (web)"
    host_prefix = "harbor"
    groups      = ["platform-users", "platform-admins"]
    section     = "Platform"
  }
  # Mattermost's web UI (chat.<domain>). Mattermost has no OIDC in Team Edition, so
  # this forward-auth is the only SSO in front of it. The API, websockets and
  # webhooks are exempt (mattermost chart, httproute-machine.yaml).
  chat = {
    name        = "Mattermost (web)"
    host_prefix = "chat"
    groups      = ["platform-users", "platform-admins"]
    section     = "Platform"
  }

  # kagent's UI (kagent.<domain>). It has no login of its own and can drive every
  # agent (and what they are allowed to do on the cluster), so platform-admins ONLY.
  kagent = {
    name        = "kagent (web)"
    host_prefix = "kagent"
    groups      = ["platform-admins"]
    section     = "Platform"
  }

  # Firefly III (personal finances, the homelab-apps repo). platform-admins ONLY,
  # on purpose: Firefly signs the user in from the e-mail authentik sends
  # (remote_user_guard, no validation of its own) and creates an account for any
  # e-mail it has not seen, so anyone allowed through becomes a Firefly user.
  # The e-mail MUST match the one of the existing Firefly account, exactly
  # (Postgres compares case-sensitively), else the user lands on an empty Firefly.
  firefly = {
    name        = "Firefly III"
    host_prefix = "firefly"
    groups      = ["platform-admins"]
    section     = "Personal"
  }
}

# GitHub login source. The OAuth App's Client ID/secret are NOT here: external
# secrets in kv/apps/authentik/credentials, delivered by the Workspace.
# Only ACTIVE members of this organization are put in any group; everyone else
# gets an account with no group, so no access and no tile.
github_org          = "IntegratedDynamic"
github_member_group = "platform-users"
# GitHub team slug -> authentik group (on top of the member group).
github_team_groups = {
  "admin" = "platform-admins"
}

# OIDC clients that used to log in through Dex. Secrets are NOT here (see
# oidc_client_secrets). `groups` = who may use the app; what it grants inside is
# the app's own mapping of the `groups` claim (platform-admins = admin).
# An admin must be able to use everything, so platform-admins is listed next to
# platform-users even though the GitHub mapping puts admins in both groups: a
# local account in platform-admins ONLY would otherwise be refused (seen in e2e).
oidc_clients = {
  # ONE public client for both the web UI and `argocd login --sso` (PKCE, no
  # secret; ArgoCD's enablePKCEAuthentication). Two clients cannot work here:
  # authentik's issuer is per APPLICATION (.../application/o/<slug>/), so a
  # separate CLI client issues tokens with ANOTHER issuer and argocd-server
  # rejects them ("id token issued by a different provider", seen live on the
  # first real `argocd login --sso`). There is no shared issuer to fall back to:
  # authentik serves no discovery document at the root.
  argocd = {
    name        = "ArgoCD"
    client_id   = "argocd"
    client_type = "public"
    redirect_uris = [
      "https://argocd.staging.scalepack.fr/auth/callback",
      # `argocd login --sso`'s fixed loopback port.
      "http://localhost:8085/auth/callback",
    ]
    groups     = ["platform-users", "platform-admins"]
    launch_url = "https://argocd.staging.scalepack.fr"
    section    = "Platform"
  }
  grafana = {
    name          = "Grafana"
    client_id     = "grafana"
    redirect_uris = ["https://grafana.staging.scalepack.fr/login/generic_oauth"]
    groups        = ["platform-users", "platform-admins"]
    launch_url    = "https://grafana.staging.scalepack.fr"
    section       = "Platform"
  }
  crossview = {
    name          = "Crossview"
    client_id     = "crossview"
    redirect_uris = ["https://crossview.staging.scalepack.fr/api/auth/oidc/callback"]
    groups        = ["platform-users", "platform-admins"]
    launch_url    = "https://crossview.staging.scalepack.fr"
    section       = "Platform"
  }
  # OpenBao: both the UI callback and `bao login -method=oidc`'s loopback port
  # (what the terraform-cli role uses). Admins only, as before.
  openbao = {
    name      = "OpenBao"
    client_id = "openbao"
    redirect_uris = [
      "https://openbao.staging.scalepack.fr/ui/vault/auth/oidc/oidc/callback",
      "http://localhost:8250/oidc/callback",
    ]
    groups     = ["platform-admins"]
    launch_url = "https://openbao.staging.scalepack.fr/ui/"
    section    = "Platform"
  }
  # headscale: who may log a device into the private network (`tailscale up`).
  # Admins only: every member device may SSH into the CI runners being debugged
  # (gitops repo's headscale policy). PUBLIC client with PKCE, like ArgoCD: no
  # secret to generate or deliver. No UI, hence no tile.
  headscale = {
    name          = "Headscale"
    client_id     = "headscale"
    client_type   = "public"
    redirect_uris = ["https://headscale.staging.scalepack.fr/oidc/callback"]
    groups        = ["platform-admins"]
    hide_tile     = true
  }
  # Forgejo, the platform's git forge. CONFIDENTIAL client (Forgejo's OpenID
  # connector sends the secret); the secret is random_password.forgejo_client_secret
  # (11-secrets/openbao/managed), delivered to Forgejo by its own ExternalSecret.
  # Platform users may log in; Forgejo decides the rest (its own accounts).
  forgejo = {
    name          = "Forgejo"
    client_id     = "forgejo"
    redirect_uris = ["https://git.staging.scalepack.fr/user/oauth2/authentik/callback"]
    groups        = ["platform-users", "platform-admins"]
    launch_url    = "https://git.staging.scalepack.fr"
    section       = "Platform"
  }
  # Harbor, the platform's container registry. CONFIDENTIAL client (Harbor
  # cannot do PKCE); the secret is random_password.harbor_client_secret
  # (11-secrets/openbao/managed), read by the authentik-managed Workspace and by
  # Harbor's own configuration. Everyone who may use the platform gets in; what a
  # user can do inside Harbor is Harbor's own project/role mapping.
  harbor = {
    name          = "Harbor"
    client_id     = "harbor"
    redirect_uris = ["https://harbor.staging.scalepack.fr/c/oidc/callback"]
    groups        = ["platform-users", "platform-admins"]
    launch_url    = "https://harbor.staging.scalepack.fr"
    section       = "Platform"
  }
}
