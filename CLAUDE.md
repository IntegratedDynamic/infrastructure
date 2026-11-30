# CLAUDE.md

This file provides guidance to Claude Code (claude.ai/code) when working with code in this repository.

## Setup

```bash
mise install          # Install all tools (kubectl, opentofu, terragrunt, helm, argocd, kind, actionlint)
.githooks/install.sh  # Configure git to use local hooks directory
```

**Before running `tofu init`/`plan`/`apply` locally against any
Scaleway-hosted state** (every root — see
`00-foundation/scaleway/README.md`'s "Cross-root reads need no manual
credential setup" section for the full explanation):

```bash
export AWS_ACCESS_KEY_ID=$(scw config get access-key)
export AWS_SECRET_ACCESS_KEY=$(scw config get secret-key)
```

OpenTofu's native `backend "s3" {}` block can only read the literal
`AWS_ACCESS_KEY_ID`/`AWS_SECRET_ACCESS_KEY` env var names for any
S3-compatible endpoint, Scaleway included — it never reads `scw` CLI config,
so `scw config info` showing valid credentials does not mean the backend has
them. Skipping this fails with an opaque `403 Forbidden` on `ListObjectsV2`
that looks identical whether credentials are missing, wrong, or real
(non-Scaleway) AWS credentials are ambient instead.

## Terragrunt (`live/`)

Every root except the Crossplane-applied `*/managed` ones runs through Terragrunt
(see `live/README.md` for the mechanics): `live/core/<core>/<root path>/` for the
platform a cluster needs, `live/clusters/<cluster>/<root path>/` for the clusters.
Each cluster says which core it uses in **one place**, `cluster.hcl`
(`core = "main"`); `live/clusters/core.hcl` derives from it the run order and the
core states the cluster reads. `live/root.hcl` generates the s3 backend (no per-root
`backend "s3"` block), picks `env/<root path flattened>-<instance>.tfvars` if the
root has it, and sets
the state key to `<root path>/<instance>/terraform.tfstate`. **Run a root with
`terragrunt` from its `live/` unit, never bare `tofu`**: bare `tofu` would silently
use an empty local state.

The Scaleway clusters have no tfvars: what they run is a **recipe**,
`live/types/main.hcl` (the `domains` map, the node count, the certificate authority), what differs between
cores is `live/core/<core>/wiring.hcl` (the domain), and the unit gives
the cluster its name. These are Terragrunt `inputs`, so a `local.auto.tfvars` or a
`-var` still overrides them.

```bash
cd live/core/main/03-storage/scaleway && terragrunt plan      # one unit
cd live/core/main && terragrunt run --all plan                # every root of the core, in dependency order
```

- Instances: `main` (the core), `staging` (the homelab cluster), `ephemeral`
  (per-PR cluster, instance `pr-<PR_NUMBER>`), `kind` (local state).
- The paid or Docker-bound units (everything under `clusters/`) are **excluded from
  `run --all`** unless `--feature=cluster=true`; run them from their own directory.
- `run --all apply` auto-approves by default; `mise.toml` sets
  `TG_NO_AUTO_APPROVE=true` so it asks per unit. Plan first.
- A saved plan works: `terragrunt plan -out=$PWD/tfplan` then `terragrunt apply $PWD/tfplan`
  (use an absolute path: Terragrunt runs OpenTofu in its cache directory).
- Some roots build resource names from `var.workspace_name`
  (`<root path flattened>-<instance>`): `01-iam/workload/scaleway`, `05-dns/scaleway`,
  `02-encryption/aws`, `03-storage/scaleway`. Renaming an instance renames live
  IAM resources: `plan` must show in-place changes only.
- One credential rule: `AWS_ACCESS_KEY_ID`/`_SECRET_ACCESS_KEY` are the Scaleway
  state key. Roots with a real `provider "aws"` use the CLI profile in their
  tfvars' `aws_profile` (`aws sso login --profile infrastructure`).
- `10-cluster/*` receive the core they run on as `var.core_*`, from Terragrunt `dependency` blocks in `live/clusters/core.hcl`:
  no bucket or key is written for them. The `*/managed` roots, run by Crossplane
  with `tofu`, still read states with `terraform_remote_state`.
- Terragrunt copies the whole repo into each unit's `.terragrunt-cache`;
  `exclude_from_copy` keeps secrets out, and a root's own `*.auto.tfvars` are
  passed from the real tree. Tooling here means Terragrunt and mise options, not
  wrapper scripts.

## Live debugging via Tailscale SSH

Any workflow that drops in the `.github/actions/debug-tailscale` step
(`.github/workflows/kind.yml`/infra#110 is the first consumer) joins the
runner to this homelab's headscale network (see "headscale" below) under
`tag:ci-debug`, with Tailscale SSH
enabled (`tailscale up --ssh`). Both a human and Claude then reach it with
plain, unmodified `ssh` — no relay session ID to paste, no shared terminal,
no custom protocol.

**Opt-in via the `tailscale` PR label** (`kind.yml`'s consumption of it,
not a property of the action itself) — not every PR needs live debugging,
and every run otherwise leaves an ephemeral node briefly joined to the
tailnet for no reason. The workflow's `on.pull_request.types` includes
`labeled`/`unlabeled` so adding the label alone re-triggers a run, no push
needed.

This replaced two upterm-based iterations (2026-09-17, same day): upterm's
`ForceCommand` forces every SSH session/shell channel into a shared
`tmux attach`, so a real non-interactive exec channel for Claude needed a
bespoke loopback HTTP+JSON server reachable only via a `ssh -L`
direct-tcpip tunnel (confirmed working, but more custom-protocol machinery
than the problem warranted — flagged during the design conversation, not
after the fact). It also left the session ID itself with no way to be
discovered except a human pasting it in. Tailscale SSH is genuine SSH
protocol end to end (no ForceCommand trick needed at all), and a runner
joins under a **predictable hostname**, so that gap disappears too. Before
upterm, `mxschmitt/action-tmate` was tried and dropped for an unrelated
reason: tmate.io's DNS had no A/AAAA records for any of its hostnames at
all, hanging session creation forever with no timeout anywhere in the
action's own code.

**Hostname**: `<job-id>-<run-id>` (`.github/actions/debug-tailscale`'s
default `hostname` input) — `github.job` (the YAML job key, e.g. `kind`),
not `github.workflow` (that workflow's free-text `name:`, which for
`kind.yml` is `kind — fast platform-apps DAG validation` — spaces and an em
dash, not a valid Tailscale hostname at all; confirmed live 2026-09-17,
first real run's debug step failed outright on it).
Derivable by anyone who knows the job ID and run ID, e.g. via
`gh run list --workflow=kind.yml --branch=<branch> --limit=1`. No
log-pasting needed on either side.

**Connecting** (identical for a human or Claude — the whole point). Always
as `runner@` — GitHub-hosted runners' actual local user, confirmed live
2026-09-17; a plain `ssh <hostname>` defaults to your own local username
and fails with `tailscale: failed to look up local user "<you>"` since
that account doesn't exist on the runner:

```bash
ssh runner@<job>-<run_id> '<command>'   # non-interactive, real exit code
ssh runner@<job>-<run_id>               # interactive shell
# or: tailscale ssh runner@<hostname>
```

Requires `tailscale` installed and logged into headscale on the connecting
machine (one-time: `tailscale login --login-server
https://headscale.staging.scalepack.fr`; `tailscale switch` goes back to
another profile).

**Authentication**: no stored secret. The job presents its own GitHub OIDC
token to `headscale-sts` (second container of the headscale pod, gitops
`services/platform/headscale`), which returns a single-use, ephemeral,
5-minute `tag:ci-debug` preauth key to this repository's jobs only. The calling
workflow's job needs `permissions: id-token: write` — `kind.yml`'s does. Access
rules (members → CI runners, never back) are the headscale policy in the same
gitops directory.

**Only while the cluster is up**: headscale runs in it. Outside those hours the
step warns and the job goes on without live debugging.

## Live-cluster testing discipline (`10-cluster/scaleway`)

Every `apply`/`hard-destroy` cycle against the Scaleway homelab costs real
time and real money (Kapsule cluster + node pool + LB + block storage, all
billed). **Never dispatch one just to "see what happens" or to re-run the
exact same untargeted test hoping for a different result.** Before every
apply, be able to state in one sentence: which specific hypothesis this run
tests, and what log/resource you will check to confirm or refute it —
_before_ hitting apply, not after it finishes.

When something breaks: go straight to the actual failing resource's own
logs (`kubectl logs`, `kubectl describe`, the specific Job/pod involved) —
immediately, on the first sign of trouble, not after the fact and not after
being asked. Aggregate signals (ArgoCD Application `health`/`sync` status,
"tofu apply exited 0") are not proof of correctness — they can be
Healthy/Complete while the actual thing they wrap did the wrong thing
internally. Cross-check specific resource state (pod logs, object status
subresources, `kubectl get` on the actual CRs involved) before declaring
anything fixed. Stopping at the first signal that happens to be convenient
is not verification.

### Validate on the branch BEFORE asking for a merge

**Never ask the user to merge a PR in order to find out whether it works.**
A merge-to-validate loop (open PR, user merges, look, find a bug, repeat) is
the single most disliked workflow here. Any change that reaches the cluster —
`gitops` chart values, `10-cluster/platform-apps`, a Crossplane-applied root
(`11-secrets/openbao/managed`, `12-monitoring/grafana/managed`) — is deployed
from the PR branch first, verified live, and only then handed over for merge.

How, with the override mechanism `10-cluster/scaleway` already has:

1. **State the hypothesis** (see above): what this run proves, and which log or
   resource confirms it.
2. **Point ArgoCD at the branch.**
   - `gitops` change: set `gitops_revision = "<branch>"` in
     `10-cluster/scaleway/local.auto.tfvars` (gitignored — keep the old values
     as commented lines; in a `git worktree` it does not exist, copy it over).
     Terragrunt copies it into its cache with the rest of that root. Edit that
     file rather than passing `-var`: a saved
     plan made with `-var gitops_revision=…` fails at `apply` with "Mismatch
     between input and plan variable value" because `local.auto.tfvars` still
     says `main`.
     **From CI instead** (a cold start the way the scheduled `up` does it):
     dispatch `scaleway.yml` with `command = apply` and its `gitops_revision`
     input set to the branch (the dispatch can come from `main`: only
     `infra_revision` follows the ref the workflow runs from). Only a manual
     dispatch can set it; push and schedule always deploy `main`.
   - `infrastructure` change reaching a Crossplane Workspace: do nothing — 
     `infra_revision` is auto-detected from the **local** checked-out branch
     of this repo (`git rev-parse --abbrev-ref HEAD`), and drives the
     Workspaces' `?ref=`. Have the branch checked out (and pushed — an
     unpushed branch silently falls back to `main`) when you run the plan, and
     keep it checked out until the apply is done (use a `git worktree` for any
     unrelated edit).
3. `cd live/clusters/staging/10-cluster/scaleway && terragrunt plan -out=$PWD/tfplan`
   (`-lock=false` for a look that must not block someone else's apply — the
   cluster is shared with other sessions), then
   confirm it only changes **revisions** plus the throwaway `wait_*` Jobs
   (`7 to add, 13–14 to change, 7 to destroy` is the normal shape of a
   repoint). Anything touching the cluster, node pool or LB is not a repoint.
4. `terragrunt apply $PWD/tfplan`, in the background. When the domains are healthy the
   gate Jobs finish in about a minute; a long gate means some Application
   is genuinely not Healthy — look at it, don't wait it out. There is no final
   "everything is Healthy" gate on Scaleway: a successful apply proves nothing
   about the Applications, check them.
5. **Verify from the real resource**, not from aggregate status: the pod's
   `describe`/logs, the live object, the Workspace's own `status`, Loki. Say
   plainly what you could *not* check (e.g. the UI rendering) and let the user
   look at that on the branch.
6. Only then ask for the merge. After it, **re-point to `main`** (restore
   `local.auto.tfvars`, check out `main` of this repo, plan + apply again):
   a cluster left on a deleted branch sits in `ComparisonError`.

Things that bit us doing this (2026-11-03/04, Crossview rollout):

- `kubectl` changes that bypass git (`rollout restart`, pod deletes) are
  blocked in auto mode and are the user's call; prefer making the workload
  roll itself (annotation on the pod template, `reloader`).
- A ConfigMap/Secret change does **not** restart a Deployment that reads it via
  `envFrom`/`configMapKeyRef` (read at pod start only): Dex kept a pre-rename
  issuer for hours. Check the pod's *actual* env/args, not the object.
- ArgoCD polls Git about every 3 minutes; a `refresh=hard` annotation on the
  Application is the harmless way to skip that wait.
- A Crossplane Workspace polls about every 10 minutes; to make it pick up a
  branch now, annotate it
  (`kubectl annotate workspace.opentofu.upbound.io <name> scalepack.fr/force-reconcile="$(date -u +%s)" --overwrite`,
  reconciles in under a second). Its `tofu` output is in Loki / the Grafana
  dashboard "OpenTofu Workspaces (apply logs)" — see
  `12-monitoring/grafana/README.md` for what is and isn't logged.
- Don't size a workload from a guess: measure the burst (`kubectl top`,
  `describe` → `OOMKilled`, exit 137) before choosing requests/limits.

## Commands

```bash
# OpenTofu format check and validate (.github/workflows/tests.yml)
mise run test

# Provider lock files
mise run lock            # Re-generate every root's .terraform.lock.hcl for darwin_arm64 + linux_amd64

# Linting
actionlint .github/workflows/*.yml   # Lint GitHub Actions workflows (also runs as pre-push hook)
```

### Re-running `providers lock`

The `.terraform.lock.hcl` in each root must cover **both** `darwin_arm64` (local dev) and `linux_amd64` (CI). Re-run `mise run lock` whenever you:

- bump a provider version constraint in any `version.tf`
- add a new provider to a root
- see a CI failure on the `Verify OpenTofu Lock Files` workflow

`mise run lock` is equivalent to:

```bash
tofu -chdir=00-foundation/aws                providers lock -platform=darwin_arm64 -platform=linux_amd64
tofu -chdir=00-foundation/scaleway             providers lock -platform=darwin_arm64 -platform=linux_amd64
tofu -chdir=01-iam/bootstrap/aws               providers lock -platform=darwin_arm64 -platform=linux_amd64
tofu -chdir=01-iam/bootstrap/scaleway          providers lock -platform=darwin_arm64 -platform=linux_amd64
tofu -chdir=01-iam/workload/scaleway           providers lock -platform=darwin_arm64 -platform=linux_amd64
tofu -chdir=02-encryption/aws                  providers lock -platform=darwin_arm64 -platform=linux_amd64
tofu -chdir=03-storage/scaleway                providers lock -platform=darwin_arm64 -platform=linux_amd64
tofu -chdir=04-vpn/wireguard-site-to-site      providers lock -platform=darwin_arm64 -platform=linux_amd64
tofu -chdir=04-vpn/wireguard-exit              providers lock -platform=darwin_arm64 -platform=linux_amd64
tofu -chdir=05-dns/scaleway                    providers lock -platform=darwin_arm64 -platform=linux_amd64
tofu -chdir=10-cluster/scaleway                providers lock -platform=darwin_arm64 -platform=linux_amd64
tofu -chdir=11-secrets/openbao/bootstrap        providers lock -platform=darwin_arm64 -platform=linux_amd64
tofu -chdir=11-secrets/openbao/managed          providers lock -platform=darwin_arm64 -platform=linux_amd64
tofu -chdir=12-monitoring/grafana/managed       providers lock -platform=darwin_arm64 -platform=linux_amd64
tofu -chdir=13-tailscale/bootstrap              providers lock -platform=darwin_arm64 -platform=linux_amd64
tofu -chdir=14-sso/managed                      providers lock -platform=darwin_arm64 -platform=linux_amd64
```

Commit the updated lock files alongside the version change.

## Architecture

Terraform roots are organized by **domain** — the top-level folder is a numeric
**pseudo-ID**, generally named after the domain's function rather than what it
literally owns (`00-foundation`, `01-iam`, `02-encryption`...). The number
roughly encodes apply order / blast-radius
across domains, though it's a convention, not something any tooling enforces.
Gaps in the sequence (`06`-`09`) are deliberate — room for future domains
without a renumbering cascade; `10-cluster` in particular was moved up from
`02-` on purpose to free up low numbers for domains like `02-encryption`.
`11-secrets` and `12-monitoring` (2026-08-24, moved from `05-secrets` and
`06-monitoring`) deliberately sit **after** `10-cluster`: both only apply
successfully once the cluster exists and gitops has deployed the tool
they configure onto it (`05-secrets/openbao/bootstrap`'s vault provider talks
to OpenBao's own live route, `06-monitoring/grafana/managed`'s grafana
provider talks to Grafana's) — numbering them ahead of `10-cluster` inverted
the apply-order convention the prefix is supposed to encode. `06` had briefly
been the first `07`-`09` gap filled (`06-monitoring/`); that gap is open again
now that monitoring moved to `12`.

The second path segment is the **cloud provider** a root targets (`aws`,
`scaleway`) — a domain with only one provider still nests under it (e.g.
`00-foundation/aws/`), so a second provider can be added later without a
restructure. Within `01-iam/`, there's a further split by **lifecycle / who
applies**: `bootstrap/` = human/admin-applied trust anchors (rare changes, need
admin creds), `workload/` = admin-applied identities that aren't trust anchors
(scoped credentials for a specific in-cluster workload, e.g. external-dns).

```
live/                          # Terragrunt wiring ("Terragrunt (live/)" above):
                               #   core/<core>/<root path>/ and
                               #   clusters/<cluster>/<root path>/, plus
                               #   root.hcl. Holds no resources — the code stays
                               #   in the numbered domains below (their paths are
                               #   pinned by the Crossplane Workspaces' ?ref=,
                               #   never move them).
modules/
  scaleway-machine-identity/   # shared: IAM application + map of policies +
                               #   rotating API key. Used by every Scaleway
                               #   identity below instead of copy-pasted HCL.
  scaleway-bucket-with-identity/ # shared: one bucket + (by default,
                               #   create_identity = true) one scoped
                               #   identity, generated/unique-by-construction
                               #   from bucket_name (wraps
                               #   scaleway-machine-identity). Used by
                               #   03-storage/scaleway's and
                               #   00-foundation/scaleway's for_each over
                               #   var.buckets/var.state_buckets — add a
                               #   bucket there by adding a map entry, not
                               #   new resources. expiration_enabled = false
                               #   opts a bucket's current-version object out
                               #   of ever expiring (state buckets).
00-foundation/
  aws/                         # domain: the base AWS layer everything else
                               #   used to depend on — the S3 bucket that USED
                               #   TO hold every root's remote state (now only
                               #   its own — see scaleway/ below), PLUS the
                               #   GitHub OIDC provider + the one role
                               #   (terraform-state-access) every workflow in
                               #   this repo assumes for state R/W.
                               #   Admin-applied.
  scaleway/                    # domain: where every other root's state now
                               #   lives (migrated 2026-08-19) — one dedicated
                               #   bucket PER CONSUMING ROOT (var.state_buckets),
                               #   not one shared bucket, since Scaleway IAM
                               #   can only scope Object Storage permissions
                               #   at the project level. See its README for
                               #   the confirmed backend config (S3 native
                               #   locking works, path-style + skip_s3_checksum
                               #   required) and the still-open follow-up
                               #   (.github/actions/terraform/action.yml isn't
                               #   updated for Scaleway-hosted backends yet).
01-iam/                        # domain: IAM identities & grants (non-AWS)
  bootstrap/
    aws/                       #   CI role scoped to 02-encryption/aws only
                               #     (KMS + IAM user/access-key CRUD, plus the
                               #     same state-bucket policy terraform-state-
                               #     access uses) — see that section below
    scaleway/                  #   Scaleway CI identity (github-ci: IAM app +
                               #     2 policies + static API key)
  workload/
    scaleway/                  #   simple scoped workload identities, one
                               #     module block per var.identities entry:
                               #     today crossplane-state (Object Storage
                               #     R/W for in-cluster applies' state reads).
                               #     DNS credentials are in 05-dns/
02-encryption/
  aws/                         # domain: AWS KMS key + dedicated IAM user for
                               #   OpenBao's auto-unseal. Standalone rather than
                               #   folded into 11-secrets/openbao (different
                               #   provider, different pattern — an AWS key/user
                               #   pair, not an OpenBao/Vault-provider resource)
03-storage/
  scaleway/                    # domain: Scaleway tool buckets + their scoped
                               #   identities — backup, velero, thanos, loki,
                               #   tempo, argo_workflows_logs today; home for
                               #   future tool buckets
04-vpn/
  wireguard-site-to-site/      # domain: WireGuard peer keypairs for the
                               #   OpenBao tunnel (11-secrets/openbao's vault
                               #   provider, not the human OIDC/UI login) —
                               #   EXPLICITLY TEMPORARY, see its own README
                               #   for why it isn't 01-iam/ or 11-secrets/ yet.
                               #   Renamed from wireguard/ once a second,
                               #   unrelated WireGuard deployment showed up
                               #   below — pure directory rename, zero state
                               #   migration (workspace_key_prefix/tfvars
                               #   filename untouched, see "Backend keys are
                               #   decoupled from paths" below)
  wireguard-exit/              # domain: a second, unrelated WireGuard
                               #   deployment — a consumer-style "exit node".
                               #   Peers route ALL their traffic through it
                               #   (real kernel IP forwarding + NAT), unlike
                               #   the site-to-site tunnel's app-layer
                               #   proxying — different scope, different
                               #   threat model, deliberately not an
                               #   extension of wireguard-site-to-site/. Own
                               #   keys, own gitops app, own README
05-dns/
  scaleway/                    # domain: what a cluster needs to manage DNS --
                               #   the external-dns identity (DNS zone records
                               #   only), also used by cert-manager's DNS01
                               #   webhook. No zone/record is Terraform-managed
10-cluster/                    # domain: the Kubernetes platform (moved up from
                               #   02- to free up low numbers for future domains)
  modules/                     #   shared Terraform behind BOTH kind/ and
                               #   scaleway/'s platform-apps DAG (infra#113)
                               #   — platform-apps-dag (the ONE module both
                               #   roots call: builds every domain's own
                               #   ArgoCD Application from a `domains` map
                               #   input, mostly sourced from live/types/
                               #   (or kind's env/*.tfvars) — see that module's own
                               #   variables.tf), argocd-base-values
                               #   (shared ArgoCD helm_release resource
                               #   sizing/GOMEMLIMIT/health-customization
                               #   values fragment). Each root's own
                               #   argocd.tf keeps only what's genuinely
                               #   environment-specific: provider/cluster
                               #   bootstrapping, OIDC login (authentik) vs. none,
                               #   and the handful of truly dynamic values
                               #   (resolved revision, root-owned Secret
                               #   dependencies) merged onto that `domains`
                               #   map before the one module call. Confirmed
                               #   live (2026-09-17) that a fully free-form
                               #   named cross-domain graph isn't
                               #   expressible in one for_each'd resource at
                               #   all (a real OpenTofu limitation:
                               #   self-referencing for_each cycles) — see
                               #   platform-apps-dag/main.tf's own header
                               #   comment for why the real DAG instead
                               #   reduces to six independently-named gates
                               #   (crds-apps/secrets-apps/backups-apps/
                               #   networking-controllers-apps/
                               #   grafana-apps), each its own resource
                               #   address so the graph stays acyclic while
                               #   every domain that doesn't need a gate
                               #   still runs in full parallel.
  platform-apps/               #   the shared Helm chart driving the DAG
                               #   above — every ArgoCD Application's own
                               #   values-*.yaml, split one per domain (see
                               #   its own README.md for the full
                               #   secrets/monitoring/backups/networking
                               #   design history). Lives at this domain's
                               #   root, not nested under scaleway/ (moved
                               #   there 2026-09-18, infra#115) — kind/ and
                               #   scaleway/ both reference it symmetrically
                               #   via modules/platform-apps-dag's own
                               #   infra_source_path default, so nesting it
                               #   under either root's own directory would
                               #   misrepresent which environment actually
                               #   owns it (neither does).
  files/                       #   non-secret, environment-agnostic static
                               #   assets referenced by more than a chart
                               #   value — today just
                               #   letsencrypt-staging-root-ca.pem (the
                               #   Let's Encrypt staging root CA scaleway/
                               #   injects into ArgoCD/Grafana's own OIDC
                               #   trust when var.letsencrypt_staging is
                               #   set). Same "domain root, not nested under
                               #   one environment's own directory" reasoning
                               #   as platform-apps/ above, even though
                               #   scaleway/ is its only consumer today.
  kind/                        #   ephemeral kind cluster — fast, free,
                               #   on-every-PR validation of the
                               #   platform-apps DAG (infra#110/#112). No
                               #   backend (local state, dies with the CI
                               #   runner) — see its own version.tf.
  scaleway/                    #   Scaleway Kapsule cluster + ArgoCD bootstrap (homelab; WIP)
11-secrets/                    # (was 05-secrets/, moved 2026-08-24 to sit
                               #   after 10-cluster — see the numbering note
                               #   above)
  openbao/                     # domain: OpenBao itself (bootstrap/ +
                               #   managed/, see that directory) —
                               #   untouched by the 2026-07-30 buckets/IAM
                               #   consolidation. bootstrap/'s AppRole
                               #   identity (managed/'s old everyday
                               #   identity) was deleted entirely 2026-09-30
                               #   (infra#115 follow-up) once OIDC
                               #   (laptop)/Kubernetes auth (in-cluster)
                               #   covered every real execution context
                               #   with no static secret to rotate — but
                               #   bootstrap/ itself came back right after,
                               #   minimal, scoped to just the one
                               #   Kubernetes-auth role Crossplane's own
                               #   Workspace needs to self-bootstrap
                               #   managed/ (its own unattended applier) —
                               #   see managed/version.tf's own
                               #   vault_auth_method comment and
                               #   bootstrap/README.md for the full "why"
12-monitoring/                 # (was 06-monitoring/, moved 2026-08-24, same
                               #   reason as 11-secrets/ above)
  grafana/                     # domain: Grafana, managed by Terraform
                               #   (just managed/ — no bootstrap/ split
                               #   unlike 11-secrets/openbao: Grafana's
                               #   admin password is already Terraform state
                               #   in 11-secrets/openbao/managed, so
                               #   managed/ authenticates as admin directly,
                               #   no minted trust anchor. Its own domain
                               #   since 11-secrets/ is scoped to OpenBao's
                               #   own config specifically, not any tool
                               #   that happens to need IaC.
                               #   Also holds the hand-written dashboard
                               #   "OpenTofu Workspaces (apply logs)" (Loki
                               #   logs of the Crossplane-run `tofu apply`s,
                               #   see its README).
13-tailscale/                  # domain: live GitHub Actions debugging
                               #   (infra#110) — the tailnet ACL + OIDC
                               #   federation trust any workflow's debug
                               #   step consumes. Own top-level domain
                               #   rather than folded into 01-iam/ (not a
                               #   Scaleway identity) — see its README for
                               #   why bootstrap/ still mirrors 01-iam/'s
                               #   lifecycle split.
  bootstrap/                   #   the tailnet ACL (SSH grant to
                               #   tag:ci-debug) + a
                               #   tailscale_federated_identity trusting
                               #   GitHub's own OIDC tokens directly — no
                               #   static secret. Human-applied trust
                               #   anchor, needs a manually-generated
                               #   Tailscale API key (chicken-and-egg, like
                               #   every other bootstrap root).
```

**The dependency spine** runs forward: `00-foundation/aws` (bucket + CI's AWS
role) → everything else, since every other root's backend USED TO point at
that bucket. As of the AWS→Scaleway state-backend migration
(`00-foundation/scaleway`, 2026-08-19, `00-foundation/aws` last, with
Terragrunt) — every root's state now lives in its own dedicated bucket under
`00-foundation/scaleway` instead (one bucket per root, see that root's
README for why). `terraform-state-access` (the role every workflow assumes
by default) is scoped to exactly S3 read/write on the AWS state bucket — no
IAM-management capability at all — but is now only load-bearing for roots
that still live there (none any more); its continued presence
in `.github/actions/terraform/action.yml` as a required input is dead weight
for every migrated root's workflow until that action is updated to pass
Scaleway credentials instead (follow-up work, not yet done). Only one other
role exists, `01-iam/bootstrap/aws`'s `openbao-unseal-ci`, and it's narrowly
scoped too: KMS + IAM user/access-key CRUD under `/openbao/`, nothing
broader, plus (via a `terraform_remote_state` lookup, not a hardcoded ARN)
the same state-bucket policy `terraform-state-access` uses — a grant that's
now vestigial too, since `01-iam/bootstrap/aws`'s own backend also migrated
to Scaleway and no longer needs it. (This two-role setup replaced a larger system, retired 2026-07-30: the
original `01-iam/bootstrap/aws` + `01-iam/ci-managed/aws-state-access` together
built a "CI can safely mint further IAM roles" mechanism — a permissions
boundary + a policy letting the CI role create/attach *any* other role under a
managed path — whose only actual consumer was minting the one role that did
state R/W. Once that role's job narrowed to exactly "read/write this bucket,"
there was no general IAM-management capability left to guard against
escalating, so the guardrail system went with it. `02-encryption/aws` needing
its own broader-than-S3 AWS rights later is why `01-iam/bootstrap/aws` came
back — but scoped to just that one domain's resource types, not "create any
role.")

**Backend keys are decoupled from paths, but by convention they're kept in
sync.** Each root pins its own `workspace_key_prefix` in `version.tf`, and the
workspace name comes from the `env/<name>.tfvars` filename — **neither is
mechanically tied to the directory**, so a `git mv` alone never breaks a
backend. As of the 2026-08-24 workspace-naming refacto, every root's prefix
mirrors its own directory path, and every workspace name is that path
flattened with hyphens and suffixed `-dev` (the environment this whole repo
runs — a personal dev homelab, never staging or prod), e.g.
`11-secrets/openbao/bootstrap` → prefix `11-secrets/openbao/bootstrap`,
workspace `11-secrets-openbao-bootstrap-dev`. Before this refacto several
roots had drifted out of sync after being moved or renamed (prefixes in the
wrong segment order, workspace names inherited from a since-renamed
directory, `10-cluster/scaleway` even carrying the misleading name
`02-cluster-staging`) — all fixed by migrating each root's state into its new
prefix/workspace via `tofu state pull` + `state push` (old state objects
left orphaned in the same bucket, never deleted — see each root's
`version.tf` header comment for its specific before/after).

**If a root's workspace name feeds a real resource name** (grep
`terraform.workspace` in `main.tf` — as of this refacto that's
`02-encryption/aws` (AWS KMS alias + IAM user; **`aws_iam_access_key.user` is
`ForceNew`**, so a workspace rename there would rotate OpenBao's unseal
credential unless the derived name is first frozen to a hardcoded local, as
`02-encryption/aws/main.tf`'s `local.unseal_name` now is), `03-storage/scaleway`,
`01-iam/workload/scaleway` and `05-dns/scaleway` (Scaleway IAM application/policy names —
confirmed in-place-renamable, no credential rotation, since Scaleway API keys
are tied to `application_id` not name) — always verify with `tofu plan`
before applying a workspace rename, and don't assume every provider handles
a name change the same way AWS's IAM access key does.

Going forward: if you move a root to a new directory, keep the prefix/
workspace in sync **only if you also migrate the state the same way**
(pull from the old location, reconfigure, push into the new one, leave the
old object orphaned). A pure `git mv` with the prefix/tfvars left alone is
still valid and zero-risk — just don't let the drift linger indefinitely
the way it did before this refacto.

### `10-cluster/*`

Terraform here is only a **one-time bootstrapper** — everything after ArgoCD is up lives in the `gitops` repo. The cluster internal state nor status will be reflected in the terraform state.

`kind/` and `scaleway/` share the platform-apps DAG's orchestration Terraform
(which ArgoCD Applications exist, gated by what) through **one** shared
module, `10-cluster/modules/platform-apps-dag` (infra#113) — each root's own
`argocd.tf` declares a `domains` map (which Applications, their `value_files`/
`parameters`, and which of six well-known gates they need) mostly sourced
from `live/types/main.hcl` (`kind/`: its `env/*.tfvars`), merges on top the handful of genuinely dynamic
values that can't be tfvars literals (resolved revision, root-owned Secret
dependencies), and calls the module once. `argocd-base-values` (the ArgoCD
`helm_release`'s own shared resource-sizing/GOMEMLIMIT/health-customization
values) stays a separate, single-call module. A fully free-form named
cross-domain graph turned out NOT to be expressible this way at all —
confirmed live (2026-09-17): a for_each'd resource referencing another
instance of itself (or of a sibling resource that references it back) via a
dynamically-chosen key is a real OpenTofu cycle, not a syntax restriction to
route around. What's real about this platform's own DAG instead reduces to
**six independently-named gates** — `crds-apps`/`secrets-apps`/
`backups-apps`/`networking-controllers-apps`/`grafana-apps`/`keda-apps` — each
pulled into its own resource address inside the module so a "regular" domain
can safely opt into `needs_crds`/`needs_secrets`/`needs_backups`/
`needs_networking_controllers`/`needs_grafana`/`needs_keda` without ever closing a loop
back into itself. See `platform-apps-dag/main.tf`'s own header comment for
the full "why," and why this is a strict precision improvement over a
generic topological-level scheme (no domain ever waits on a gate it doesn't
actually need). Each root's own `argocd.tf` keeps only what's genuinely
environment-specific: which domains it wires up (a full list for
`scaleway/`, a trimmed one for `kind/` — see that root's own `argocd.tf`
header comment for exactly what's dropped and why), and ArgoCD's own
login/exposure config (OIDC via authentik for `scaleway/`, none for
`kind/`'s ephemeral, single-use cluster). `10-cluster/local` (the old
minikube dev entry) was removed
entirely (infra#113) — it never shared this structure (deployed only ArgoCD +
`bootstrap`, none of the platform-apps DAG) and was redundant with `kind/` as
a fast, disposable Kubernetes target.

### `10-cluster/kind/`

Fast, free, on-every-PR validation of the platform-apps DAG
(infra#110/#112, `.github/workflows/kind.yml`) against a disposable `kind`
cluster — no backend (local state, dies with the CI runner, see its own
`version.tf`), no `bootstrap`/gitops app-of-apps Application (unlike the old
`10-cluster/local`, see `argocd.tf`'s header comment for why that was tried
and reverted). OpenBao is bootstrapped from a REAL restore of the production
raft snapshot (not a fresh throwaway instance) so the domains that consume
its secrets can actually be validated — see `main.tf`'s header comment for
the full "why" and the trade-offs that implies.

### `10-cluster/scaleway/`

Same bootstrap pattern as `kind/`, but with the Kapsule cluster + node pool (`DEV1-M`, min=0/max=3) instead, ArgoCD wired to a real OIDC login (authentik), and every platform-apps domain (`monitoring-apps`/`wireguard-apps`/`crossplane-apps` included).

**Secrets/monitoring/backups/networking (infra#84, 2026-08-24 + scope
addition 2026-08-25):** OpenBao+ESO, monitoring
(kube-prometheus-stack/loki/tempo/alloy/otel-collector, NOT Grafana — that
stays in `gitops`), Velero, and cluster networking (envoy-gateway,
cert-manager + its Scaleway DNS01 webhook, external-dns, gateway-config —
NOT the per-product `*-gateway` HTTPRoute charts like `grafana-gateway`, which
stay in `gitops`) were extracted from `gitops` repo's `bootstrap`
app-of-apps into the shared `10-cluster/platform-apps/` chart (moved out of
this root's own directory 2026-09-18, infra#115 — see that domain's own
tree entry above) — four ArgoCD
Applications (`secrets-apps`/`monitoring-apps`/`backups-apps`/`networking-apps`,
created via `argocd.tf`'s `argocd_platform_apps` helm_release, same
`argocd-apps` chart mechanism `bootstrap` itself uses) that start in
parallel with each other and must reach Healthy before `bootstrap`'s own
Application resource is even created — a real Terraform `depends_on`
(`null_resource.wait_platform_apps_healthy`, polling via `kubectl` +
a self-generated kubeconfig), not an ArgoCD sync-wave, since ArgoCD has no
native ordering primitive across independent top-level Applications (only
within one parent's own sync — see `platform-apps/README.md`). The actual
product charts (`services/platform/openbao/chart`, `monitoring/chart`, ...)
are untouched, still pulled from the `gitops` repo — only which parent
Application claims them as managed resources moved. Four credentials
Terraform already originates (thanos/loki/tempo/velero Object Storage
access keys, from `03-storage/scaleway`) are now written directly as
`kubernetes_secret` resources in this root's `main.tf` instead of via
OpenBao+ESO's `ExternalSecret` round-trip — OpenBao (`11-secrets/openbao/managed`)
still gets the same values written to it independently, staying the
audited source of truth, but ESO is no longer in the delivery path for
these four. `networking-apps`' own two secrets
(`cert-manager-webhook-secret`/`external-dns-secret`, the Scaleway
Domains/DNS API credential) deliberately keep the OpenBao+ESO
`ExternalSecret` path unchanged instead — Terraform doesn't originate that
credential the way it does the four Object Storage ones, so there's nothing
to gain by bypassing ESO there (self-heals against `secrets-apps` the same
way every other `*-secret` chart in `gitops`'s `bootstrap` already
tolerates). `gateway-config`'s own dependency on Velero (its cert-restore
PreSync hook) is left ungated for the same "already self-contained,
fails open" reason documented in `platform-apps/README.md` — no
Terraform-level wait between `networking-apps` and `backups-apps`.
`monitoring`/`velero` namespaces are Terraform-managed
(`kubernetes_namespace`, same pattern `openbao`'s namespace already used)
purely because these Secrets must exist before ArgoCD's own
`CreateNamespace=true` would otherwise create them — every other extracted
app's namespace is still ArgoCD-created, unaffected. See
`platform-apps/README.md` for the full design rationale (including the
namespace and secret-delivery decisions), and `gitops` repo's
`bootstrap/README.md` for what changed on that side.

### `00-foundation/aws/`

The org S3 bucket that held **every** root's remote state before the move to Scaleway (built on `terraform-aws-modules/s3-bucket`: versioning, SSE, public-access block, TLS-only). Its own state now lives in Scaleway too (`id-terraform-state-00-foundation-aws`, moved with Terragrunt). Also creates the GitHub OIDC provider and the one role, `terraform-state-access` (via `terraform-aws-modules/iam`), every GitHub Actions workflow in this repo assumes — trust scoped to `repo:IntegratedDynamic/infrastructure:*`, policy scoped to exactly S3 list/get/put/delete on the state bucket, nothing else. Wired to CI via `vars.AWS_TERRAFORM_ROLE_ARN`. Applied by an admin (this root creates the very identity CI would otherwise need to apply it). See its README.

### `00-foundation/scaleway/`

Scaleway counterpart to `00-foundation/aws/` — and, as of 2026-08-19, where
every root's state lives. Unlike
the AWS bucket (one bucket, many `workspace_key_prefix` values), this is
**one dedicated Object Storage bucket per consuming root module**
(`var.state_buckets`, a `for_each` map — add a future root's bucket by
adding a map entry, no new resources) — Scaleway IAM can only scope Object
Storage permissions at the project level, so a shared bucket would give every
root's CI identity read/write on every other root's state with no way to
narrow it, worse than the AWS setup's already-documented lack of per-root
isolation. Built on `modules/scaleway-bucket-with-identity` (the same module
`03-storage/scaleway` uses) — as of 2026-08-19, each bucket gets its **own**
dedicated identity by default (`create_identity = true`, generated/
unique-by-construction names from `bucket_name`), not one shared identity
for all buckets; a root needing broader Scaleway rights sets
`create_identity = false` and gets its identity in `01-iam/` instead. This
root's own state is self-hosted here too
(`state_buckets["foundation_scaleway"]`) — bootstrapped the same one-time
chicken-and-egg way `00-foundation/aws` was: created while its state still
lived in the AWS bucket, then repointed and migrated.

The migration procedure was rehearsed first against a throwaway root
(`99-scratch/migration-test`, since deleted) — confirmed working — then
rolled out to every real domain (`01-iam/*`, `02-encryption/aws`,
`03-storage/scaleway`, `04-vpn/*`, `11-secrets/openbao/*`,
`12-monitoring/grafana/*`, `10-cluster/scaleway`) plus this root itself. See
this root's README for the confirmed findings: `use_lockfile` native S3
locking works against Scaleway, and the required backend config is
`use_path_style = true` + `skip_s3_checksum = true` + a literal
`endpoints.s3` — a Terraform hard constraint (`backend` blocks can't
reference variables) that's why those five lines are repeated verbatim in
every migrated root's `version.tf` rather than parametrized.

Every `data "terraform_remote_state"` cross-root read repo-wide (there are
~11 of them — see `11-secrets/openbao/managed/main.tf` for the densest
cluster, 4 in one file) was updated to point at the new buckets too, and
**parametrized**: bucket/key are now named variables set in that root's
`env/*.tfvars` (visible as config), not hardcoded literals in `.tf`. The
`data` source's own technical Scaleway-endpoint attributes (region,
`skip_*`, `endpoints`) — unlike a `backend` block — CAN reference locals, so
each file with cross-root reads defines one `local.scaleway_state_backend`
merged into every `config` block instead of repeating those five lines per
data source.

**Known follow-up, not yet done**: `.github/actions/terraform/action.yml`
still only knows how to assume an AWS role for backend state R/W — every
migrated root's workflow needs it updated to pass Scaleway credentials via
`-backend-config` instead (needed *specifically* for roots that also carry a
real `provider "aws"` block, e.g. `02-encryption/aws`, since Terraform's s3
backend and that provider both read `AWS_ACCESS_KEY_ID`/
`AWS_SECRET_ACCESS_KEY` — colliding if both need real values at once).
Locally this was worked around per-command with an explicit
`-backend-config=<gitignored file>` instead of ambient env vars. The
rehearsal bucket (`state_buckets["scratch"]`) is intentionally left in
place, `prevent_destroy` included — cleanup is a manual admin action on
their own timeline, not something to automate away.

### `01-iam/bootstrap/aws/`

CI role (`openbao-unseal-ci`) scoped to exactly what `02-encryption/aws` needs: full CRUD (create/read/update/**destroy**) on a KMS key + alias (necessarily unscoped by resource — KMS key IDs are random, `kms:CreateKey` has no resource-level permission support) and on an IAM user + access key scoped to the `/openbao/` path (matching that root's `aws_iam_user` path). Also attaches the same state-bucket policy `terraform-state-access` uses — read via a `data.terraform_remote_state` lookup at `00-foundation/aws`, not hardcoded — so this role can read/write the bucket for its own backend too. OIDC-trusted, scoped to `repo:IntegratedDynamic/infrastructure:*`. No general IAM-management capability (can't create roles, can't touch anything outside `/openbao/`), unlike the original `01-iam/bootstrap/aws` this replaces the *name* of but not the *design* of.

### `01-iam/bootstrap/scaleway/`

Standalone root that stands up the **Scaleway IAM identity GitHub Actions uses to authenticate to Scaleway**: a dedicated IAM application + two policies (`Kubernetes`/`VPC`/`PrivateNetworks` FullAccess + `IPAMReadOnly` for cluster management; Object Storage + IAM application/policy management for the storage domain's CI workflow) + an API key, via `modules/scaleway-machine-identity`. GitHub secrets (`SCW_ACCESS_KEY` / `SCW_SECRET_KEY`) are set manually via `gh secret set` (Infisical, which used to carry this, is retired). Keyless GitHub-OIDC → Scaleway is a non-goal — blocked upstream (Scaleway IAM is not an OIDC relying party). See `01-iam/bootstrap/scaleway/README.md`.

### `01-iam/workload/scaleway/`

One `module "identities" { for_each = var.identities }` block (via `modules/scaleway-machine-identity`, single policy per identity — this domain is for simple scoped workload credentials, not CI trust anchors) — one identity today: `crossplane-state` (Object Storage R/W, project-scoped, the state credentials of the Crossplane Workspaces — its key leaves the admin's machine and lands on the cluster itself). Add a future workload identity by adding a map entry to `var.identities`, no new `.tf` resources; its keys come out of the `access_keys`/`secret_keys` map outputs. The DNS identity moved to `05-dns/scaleway`: a domain is named after what it provides, not after the API it calls.

### `05-dns/scaleway/`

What a cluster needs to manage DNS: the `external-dns` identity (Scaleway `DomainsDNSFullAccess`, scoped to the project scalepack.fr's zone lives in), used in-cluster by external-dns and cert-manager's DNS01 webhook. Outputs `access_key`/`secret_key`, read by `10-cluster/scaleway` and `11-secrets/openbao/managed`. No DNS zone or record is Terraform-managed here.

### `02-encryption/aws/`

AWS KMS key + a single-purpose IAM user for OpenBao's `seal "awskms"` auto-unseal (OpenBao runs on Scaleway Kapsule, not AWS, so there's no instance profile to lean on — a static AWS access key is required). Standalone domain rather than folded into `11-secrets/openbao/` (different provider/pattern — plain AWS resources, not an OpenBao/Vault-provider resource) or left in `03-storage/scaleway` (not a bucket, not really "storage"). Managed via the `01-iam/bootstrap/aws` role above — see the root's `main.tf` header comment for the full apply-path rationale. Moved here from `06-openbao-unseal/aws` to free up a low domain number. `local.unseal_name` is hardcoded rather than derived from `terraform.workspace` — see "Backend keys are decoupled from paths" above for why.

### `03-storage/scaleway/`

Scaleway tool buckets + their scoped identities, each with its own bucket AND its own workload identity — kept as separate buckets/identities (not a shared bucket) because Velero writing into a shared bucket once broke OpenBao's `s3cmd`-based retention cleanup (confirmed live 2026-07-28), and Scaleway IAM can't scope Object Storage permissions below project level anyway. Six today: `backup` (OpenBao's own raft snapshots), `velero` (Kubernetes backups), `thanos` (Prometheus TSDB block storage, near-term/no-GLACIER), `loki` (log chunk storage, 1-day rolling retention matching Loki's own compactor), `tempo` (trace block storage, same 1-day shape), `argo_workflows_logs` (archived Argo Workflows container logs, same 1-day shape). One `module "buckets"` block with `for_each = var.buckets` (via `modules/scaleway-bucket-with-identity`) instantiates every bucket in `main.tf` — add a future tool bucket by adding a map entry to `var.buckets`, no new `.tf` resources. Renamed from `03-backup/scaleway` (which also held the OpenBao unseal KMS resources, now `02-encryption/aws`).

### `13-tailscale/bootstrap/`

**Superseded by headscale** (see "headscale" above), pending removal. The Tailscale-side trust anchor for live GitHub Actions debugging (infra#110, see "Live debugging via Tailscale SSH" above) — a `tailscale_acl` with TWO grants for `tag:ci-debug` (confirmed live 2026-09-17 that both are required: the `ssh` block alone governs SSH auth but grants no network reachability, so a general `acls` entry -- `autogroup:member` → `tag:ci-debug:*` -- is what actually gets a tag:ci-debug node into a member device's netmap at all; without it the node doesn't even appear as a peer despite joining successfully) plus a `tailscale_federated_identity` trusting GitHub Actions' own OIDC tokens directly (`issuer = token.actions.githubusercontent.com`, `subject = repo:IntegratedDynamic/infrastructure:*`, mirroring this repo's existing AWS OIDC trust scope) — `.github/actions/debug-tailscale` presents the calling job's own token, no static secret ever stored in GitHub. A `01-iam/bootstrap/`-style trust anchor in spirit (human-applied, rare changes, needs a manually-generated Tailscale API key — same chicken-and-egg every other bootstrap root has) but kept as its own top-level domain since it isn't a Scaleway identity; `13-tailscale/workload/` is a natural place for future scoped per-project Tailscale identities without a restructure. `tailscale_acl`'s `overwrite_existing_content = true` means an apply **replaces** the tailnet's whole policy file, not merges — see the root's own README before ever running `apply` here.

### `14-sso/managed/`

authentik-as-code (infra issue #135), the platform's single identity provider
(it replaced Dex): groups, forward-auth applications (one proxy provider +
application + group bindings per app, which also drives each user's per-group
"My applications" tiles), the OIDC providers of the platform's own apps
(ArgoCD, Grafana, Crossview, OpenBao: `oidc.tf`), the GitHub login source with
its org/team -> group mapping (`github.tf`), the login page (`login.tf`),
passkeys so a user can sign in without GitHub (`passkey.tf`) and the imported
embedded outpost.
Users/membership are NOT in code, by design: `platform-admins` is an authentik
superuser group (Admin interface) and guests join through per-group invitation
flows (passkey only, see the root's README). Applied unattended by the
`authentik-managed` Crossplane Workspace (`gitops` repo), authenticating with
authentik's akadmin bootstrap token from OpenBao
(`kv/apps/authentik/eso-generated`). Own state bucket
(`00-foundation/scaleway`'s `sso_managed`). authentik itself is the `sso-apps`
platform-apps domain. ArgoCD is ONE public PKCE client for both its UI and
`argocd login --sso`: authentik's issuer is per application, so a separate CLI
client would issue tokens argocd-server rejects. See that root's README.

**What a cluster `down` loses**: the Terraform above is recreated from code, but
users, group membership, **passkeys** and GitHub links live only in authentik's
Postgres volume, which a `down` deletes (StorageClass reclaim `Delete`, cluster
created with `delete_additional_resources`). So the volume is snapshotted every 4
hours by a Velero schedule (`authentik-data`, gitops `velero` chart, kept 60 days so
the latest snapshot survives a long downtime: native Velero TTL, no job managing the
lifecycle; the bucket goes to GLACIER at 90 days, hence not more) and put back
on a fresh cluster by `authentik-restore`, the FIRST wave of the `sso-apps` domain
(gitops `services/platform/authentik/restore`, see its README). It is in `sso-apps`
and not in `backups-apps` on purpose: `backups-apps` is a gate other domains wait on,
and a problem restoring authentik must hold back only authentik; `sso-apps`
`needs_backups`, never the reverse, so it cannot deadlock. It never touches an
existing volume and fails closed rather than starting authentik on an empty database
when a backup should exist. A snapshot is crash-consistent and up to 4 hours old.
The restore logic is ONE generic chart in the gitops repo (`charts/velero-pvc-restore`,
see its README: what it checks, the restore drill), also used for Firefly III's two
volumes (schedule `firefly-data`, restore entry in the homelab-apps bootstrap), which
has no domain here: Firefly is deployed after the whole platform, Velero included.

## headscale (self-hosted Tailscale control server)

The replacement for Tailscale's SaaS control plane, at
`https://headscale.staging.scalepack.fr`; clients stay the official `tailscale`
ones. A platform app **not managed by Terraform**: charts, config and access policy
live in the `gitops` repo (`services/platform/headscale`, see its README for
joining a device, administration and upgrades). This repo only deploys it
(`headscale-apps` domain, `values-headscale.yaml`; route in
`networking-resources-apps`) and declares its authentik OIDC client
(`14-sso/managed`, public PKCE client, `platform-admins` only). Relays are
Tailscale's public DERP servers.

Accepted trade-off: it is **down whenever the cluster is** (office-hours
schedule): no new registration, login or network update then; established tunnels
hold until a client restarts. Its database and keys live only on its volume,
snapshotted every 4 hours (`headscale-data`) and restored on a fresh cluster by
`headscale-restore`, same mechanism as authentik above.

**Tests**: only native checks (the gitops repo's CI lints the charts and runs
`headscale policy check` on the policy). Propose the tooling before adding test
code to these repos.

**CI**: `.github/actions/debug-tailscale` joins this network through
`headscale-sts`, a third-party stopgap until headscale does workload identity
federation itself (juanfont/headscale#3303); remove it then.
`13-tailscale/bootstrap` and the `TS_*` secrets are the previous Tailscale SaaS
setup: no workflow of this branch uses them any more, and they can be removed
once the headscale path has been seen working on `main`.

## wiki (documentation, Wiki.js 3)

At `https://docs.staging.scalepack.fr`. Charts, setup and limits live in the
`gitops` repo (`services/platform/wiki`, see its README); this repo only deploys it
(`wiki-apps` domain, `values-wiki.yaml`; route in `networking-resources-apps`) and
declares its authentik groups (`platform-editors`, `platform-auditors`) and OIDC
client (`14-sso/managed`; secret generated by authentik).

**Exception to "reproducible from git"**: the wiki's own configuration (login
strategy, groups' rights, Trust Proxy) is set by hand in its administration area
and lives in its database, restored from the `wiki-data` Velero snapshots like
authentik's. A wiki started on an empty database must be set up again.

Scaled to zero by KEDA: while idle, its scheduled jobs (storage sync included) do
not run. Like every app of the cluster, it is down outside the office-hours
schedule.

## Conventions

**Branches**: `<type>/<description>` — lowercase, hyphens only. Types: `feature/`, `bugfix/`, `hotfix/`, `ci/`, `chore/`.

**Commits**: Conventional Commits — `<type>[scope]: <description>`. Types: `feat`, `fix`, `docs`, `style`, `refactor`, `perf`, `test`, `chore`, `ci`.

**PRs**: After each commit + push on a branch, create a draft PR if none exists. Title: `<type>: description`. Body: context, changes, linked issues (`Closes #123`), test instructions. Use [Conventional Comments](https://conventionalcomments.org/) in reviews (`praise`, `nitpick`, `suggestion`, `issue`, `todo`, `question`, `thought`).

**OpenBao content is Terraform, never manual**: anything that must exist in OpenBao (a KV secret, a policy, an auth role...) is declared in `11-secrets/openbao/managed` via Terraform — never a hand-run `bao kv put`/`bao write`, even for a one-off or an externally issued secret (a Slack token, a GitHub App key...).

**Internal vs external secrets (two lifecycles, one layout `kv/apps/<app>/...`)**: an *external* secret (someone must supply the value: a Slack token, a GitHub App key...) lives in `kv/apps/<app>/credentials`, owned by Terraform as described here — a human seed apply when one is first introduced is expected and unavoidable. An *internal* secret (a purely random string nobody outside the cluster needs) lives in `kv/apps/<app>/eso-generated` and is generated in-cluster by ESO, in the consumer's own chart: `Password` generators -> local Secret -> `PushSecret` (`updatePolicy: IfNotExists`, whole Secret in one object) -> OpenBao -> `ExternalSecret`. No Terraform apply or Crossplane Workspace sits on its path, which removes the chicken-and-egg (a Workspace downstream of the secrets gate cannot create a secret that gate waits for). Terraform never declares an object named `eso-generated`. The `eso-generate` policy (`11-secrets/openbao/managed`) scopes ESO to exactly `kv/{data,metadata}/apps/+/eso-generated`; see its comment for why it cannot be create-only (overwrite protection is the PushSecret's `IfNotExists`) and why it repeats `read` (Vault applies only the most specific matching rule). Reference implementation: `gitops` `services/platform/authentik/secret`. Existing random secrets in `11-secrets/openbao/managed` migrate opportunistically, not in bulk. The goal is that a **fresh cluster is reproducible from git with no manual step**. A secret that can't be generated (issued by a third party) still gets its `vault_kv_secret_v2` resource there, fed through a `sensitive` variable, like `secrets_sync_github_eso_private_key`; secrets Terraform can mint itself use `random_password`. If delivering such a value to the Crossplane-applied Workspace is the hard part, solve that (it is the real work) rather than falling back to a manual write. Applying that root is itself done through Crossplane (the unattended `openbao-managed` Workspace), the convenient path — prefer it to a local `tofu apply`.

**Per-instance variables**: a root declares them in `env/<root-path-flattened>-<instance>.tfvars`; Terragrunt picks the file from the unit's path ("Terragrunt (`live/`)" above). The `*/managed` roots keep the former workspace convention, since Crossplane runs `tofu` on them directly: the filename is the OpenTofu workspace name. The reusable **composite action `.github/actions/terraform`** takes `unit` (a Terragrunt unit under `live/`) + `command` (`plan`/`apply`/`destroy`/`hard-destroy`) + `state-backend` + `aws-role-arn` (all non-secret inputs) and runs `terragrunt` in that unit, after minting an Infisical OIDC token (skippable) and assuming the AWS role via OIDC. The action takes **no secret inputs**: provider credentials (`SCW_*`, `INFISICAL_MACHINE_IDENTITY_ID`) are read from the job env. The calling **workflow** owns the trigger→command mapping (push → apply, schedule → destroy, else plan), the `concurrency` guard, and the `environment` that scopes credentials — Scaleway keys live in the `scaleway` environment and are exposed to the action as job `env:` (never as plain inputs). The repo must be checked out before calling the action (it is a local action). Per-run values a unit reads with `get_env()` (`PR_NUMBER`, `HEAD_REF`, see `live/clusters/ephemeral`) are set in the job `env:` like the credentials.

<!-- SPECKIT START -->
For additional context about technologies to be used, project structure,
shell commands, and other important information, read the current plan:
`specs/001-backup-s3-foundation/plan.md`
<!-- SPECKIT END -->

## Roadmap conventions

Vocabulaire de specs/roadmap (EARS, `Done quand:`/`Dépend de:`, phases Spec Kit) :
@../orchestration/CONVENTIONS.md

> Fallback : si ce repo est cloné seul (le `@import` ci-dessus ne résout pas),
> le fichier vit dans le repo d'orchestration `orchestration/CONVENTIONS.md`
> (source de vérité de la roadmap cross-repo).
