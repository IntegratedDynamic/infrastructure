# live/ — Terragrunt

`modules/` holds the code, `live/` says *what is deployed, with which values and
which state*. There is one core and a few clusters, and one state for each.

```
live/
  root.hcl                   # shared by every unit: state, local overrides, retries
  core/main/
    platform/                # the core: modules/core, ONE state
      terragrunt.hcl         #   scalar values
      state-buckets.hcl      #   the state buckets
      tool-buckets.hcl       #   backup, velero, thanos, loki, tempo, harbor...
      identities.hcl         #   scoped workload identities
    openbao-bootstrap/       # apart: needs a live cluster and OpenBao's root token
    wiring.hcl               # what differs between cores (the domain)
  clusters/
    cluster.hcl              # shared: which core, its outputs, opt-in for run --all
    staging/                 # the homelab, *.staging.scalepack.fr
    ephemeral/               # one state per PR (instance.hcl)
    kind/                    # disposable kind cluster, local state
  types/                     # recipes: main.hcl (Scaleway), kind.hcl
```

## Commands

```bash
aws sso login --profile infrastructure   # the core has AWS resources
mise run core plan
mise run core apply

sops live/core/main/openbao-secrets/secrets.sops.yaml   # add / edit an external secret
mise run openbao-secrets apply                          # see modules/11-secrets/openbao/secrets

mise run staging plan
mise run staging apply
mise run staging destroy
mise run hard-destroy staging            # fast: forget in-cluster resources, then destroy

PR_NUMBER=123 HEAD_REF=<branch> mise run ephemeral plan
mise run kind apply
```

Arguments go to Terragrunt unchanged. The tasks load the state credentials from
the `scw` CLI. Running `terragrunt` by hand in a unit folder works too, after:

```bash
export AWS_ACCESS_KEY_ID=$(scw config get access-key)
export AWS_SECRET_ACCESS_KEY=$(scw config get secret-key)
```

A saved plan needs an absolute path (OpenTofu runs in the cache directory):
`mise run core plan -out=$PWD/tfplan`, then `mise run core apply $PWD/tfplan`.

## State

| Unit | Bucket | Key |
|---|---|---|
| `core/main/platform` | `id-terraform-state-core` | `core/main/platform/terraform.tfstate` |
| `core/main/openbao-bootstrap` | `id-terraform-state-core` | `core/main/openbao-bootstrap/terraform.tfstate` |
| `clusters/staging` | `id-terraform-state-clusters` | `clusters/staging/terraform.tfstate` |
| `clusters/ephemeral` | `id-terraform-state-clusters` | `clusters/ephemeral/pr-<N>/terraform.tfstate` |

The bucket follows the first folder, the key is the unit's path. **Moving or
renaming a unit changes its key**: copy the state object, then start from a plan
with no destroy.

The `*/managed` roots are not Terragrunt units: Crossplane runs `tofu` on them,
with their own backend and `env/<workspace>.tfvars`. `openbao/managed` reads the
core's state.

## Values

Values are Terragrunt `inputs`; there are no tfvars files for the core and the
clusters. A gitignored `*.auto.tfvars` placed **in the unit's folder** overrides
them (e.g. `live/clusters/staging/local.auto.tfvars` to point `gitops_revision`
at a branch).

The suffixes such as `03-storage-scaleway-main` in `modules/core/main.tf` are the
names the live IAM resources carry. Changing `core_name` renames them.

## Good to know

- `terragrunt run --all plan` from `live/` skips the clusters unless
  `--feature=cluster=true`. `mise.toml` sets `TG_NO_AUTO_APPROVE=true`.
- A cluster plan reads the core's outputs from its state: apply the core first.
- Bare `tofu` in a module uses a local, empty state. Use Terragrunt.
- Each unit's `.terraform.lock.hcl` lives next to it (Terragrunt manages it).
  `ephemeral` uses the same module as `staging`: keep their locks alike.
- Backend bootstrap is off: the core declares its own buckets. Creating a core
  from nothing needs its state bucket created by hand once, then imported.
