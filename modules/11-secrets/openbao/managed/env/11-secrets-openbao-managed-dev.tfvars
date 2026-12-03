# Everything sensitive (oidc_client_secret, var.root_token for an emergency
# apply) is in a gitignored local.auto.tfvars instead. This file names the
# tofu workspace ("11-secrets-openbao-managed-dev") and carries the non-secret
# cross-state reads.

core_state_bucket = "id-terraform-state-core"
core_state_key    = "core/main/platform/terraform.tfstate"

# Kept in sync with 10-cluster/scaleway's own letsencrypt_staging (false since the
# switch to Let's Encrypt PROD certs; see that root's env tfvars). When true,
# OpenBao's oidc_discovery_ca_pem is the LE staging root and its server-side OIDC
# discovery call trusts ONLY that, so it rejects the prod certificate the gateway
# serves with "x509: certificate signed by unknown authority". This root was
# left at true when the cluster root flipped, which only surfaced when the
# discovery URL changed to authentik (the config is validated at write time).
# Flip both roots together when moving between staging and prod certs.
letsencrypt_staging = false

# var.domain -- must match 10-cluster/scaleway's own var.domain for this
# same cluster (see that root's env tfvars). Kept manually in sync, same
# pattern letsencrypt_staging above already uses -- no cross-root read for
# a plain string.
domain = "staging.scalepack.fr"
