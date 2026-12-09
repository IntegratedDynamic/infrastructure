# One entry per Terraform state bucket (infra-modules: 00-foundation/scaleway).

inputs = {
  state_buckets = {
    # The states written by live/ (see live/root.hcl).
    # No identity for "core": it is applied by an admin only.
    core = {
      bucket_name     = "id-terraform-state-core"
      create_identity = false
    }
    # Its identity is CI's state credential (modules/11-secrets/openbao/managed
    # pushes it to GitHub as SCALEWAY_STATE_*).
    clusters = {
      bucket_name = "id-terraform-state-clusters"
    }

    # The */managed roots, applied by Crossplane with tofu (not Terragrunt units):
    # each keeps its own bucket, named after the root's former path.
    secrets_openbao_managed = {
      bucket_name = "id-terraform-state-05-secrets-openbao-managed"
    }
    monitoring_grafana_managed = {
      bucket_name = "id-terraform-state-06-monitoring-grafana-managed"
    }
    sso_managed = {
      bucket_name = "id-terraform-state-14-sso-managed"
    }
  }
}
