# From "one store reads kv/apps/*" to "a namespace reads its own kv/apps/<ns>/*"

Today ESO's `ClusterSecretStore openbao` logs in with one role (`external-secrets`,
policy `eso-read`) that reads **all** of `kv/apps/*` minus a growing deny-list.
The target: each namespace has its own `SecretStore` and role, and a policy that
only opens `kv/apps/<its namespace>/*`. A secret is written once per namespace
that reads it (`secret-copies`); who reads what is the `consumers` list.

**Status (2026-12-10): phases 1 and 2 are done and the old objects of phase 3 are
forgotten; the per-namespace enforcement (a `SecretStore` and a templated policy per
namespace, then dropping `eso-read` and its denies) is NOT done.** What is in place:
every secret exists at its own `kv/apps/<namespace>/<name>`, every reader reads it.

This is a migration across two repos, in three phases. The order is not a
preference: gitops reads the old paths, so they must stay until it switched.

1. **infrastructure (this change, additive).** The new paths below are written
   next to the old ones. Nothing that reads today is affected.
2. **gitops.** Each reader switches to its new path (and, later, to a per-namespace
   `SecretStore`). One PR, tested on its branch.
3. **infrastructure (cleanup).** Drop the old resources of `managed/main.tf`,
   delete the old objects as an admin (the Workspace cannot delete `kv/apps/*`),
   then replace `eso-read` and its 12 `deny` by the namespace policy.

## Moved to the SOPS catalog (human-supplied) — `mise run secret`

| Old path (still there) | New path | Fields | Reader |
|---|---|---|---|
| `apps/kagent/openrouter` | `apps/kagent/openrouter` (same) | `OPENROUTER_API_KEY` | `kagent` |
| `apps/service-claude-remote/credentials` | `apps/service-claude-remote/claude-remote-github-app` | `app-id`, `installation-id`, `private-key` | `service-claude-remote` |
| `apps/service-claude-worker/credentials` | `apps/service-claude-worker/claude-worker-github-app` | same | `service-claude-worker` |
| `apps/authentik/credentials` | `apps/crossplane-system/authentik-github` | `github-client-id`, `github-client-secret` | `crossplane-system` (authentik-managed Workspace) |
| `apps/workspace-events/slack` | `apps/crossplane-system/workspace-events-slack` | `token` | `crossplane-system` |

Names are unique across the catalog (it is a map), hence the renames of the two
`credentials`. The resources of `managed/main.tf` are forgotten (`removed`,
`destroy = false`): the old objects stay for the current readers.

## Written by `managed` (random or from the core), copies in `copies.tf`

| Old path (still written) | New path(s) | Fields |
|---|---|---|
| `apps/external-dns/scaleway-dns-credentials` | `apps/external-dns/…` (same object, adopted by `moved`) and `apps/cert-manager/scaleway-dns-credentials` | `SCW_ACCESS_KEY`, `SCW_SECRET_KEY` |
| `apps/grafana/admin` | `apps/monitoring/grafana-admin`, `apps/crossplane-system/grafana-admin` | `admin-user`, `admin-password` |
| `apps/workspace-webhook/credentials` | `apps/crossplane-system/workspace-webhook` | `hmac-secret` |
| `apps/firefly/credentials` | `apps/firefly-iii/firefly-credentials` | `app-key`, `db-password` |
| `apps/authentik/oidc-clients` (5 clients in one object) | `oidc-grafana` → `monitoring`, `crossplane-system`; `oidc-crossview` → `crossview`, `crossplane-system`; `oidc-harbor` → `harbor`, `crossplane-system`; `oidc-forgejo` → `forgejo`, `crossplane-system`; `oidc-openbao` → `crossplane-system` | `client-secret` each |

The five OIDC secrets used to share one object, so each app could read the other
four. They are now separate; `crossplane-system` reads all five (it creates the
authentik providers).

## Already where they should be (nothing to do)

`apps/crossview/credentials`, `apps/service-claude-worker/webhook`,
`apps/service-claude-remote/grafana`, `apps/harbor/scaleway-s3-credentials`: the
path is the namespace that reads.

## Left out, on purpose

- **`apps/secrets-sync/github/*`** (5 objects): a pipeline that pushes secrets to
  GitHub, mixing human values and the core's Scaleway keys, with nested paths. The
  reader is the `secrets-sync` namespace already. To revisit once the catalog
  accepts nested names.
- **No reader in gitops** (credentials are now written straight to Kubernetes by
  Terraform): `apps/velero/…`, `apps/monitoring/{thanos,loki,tempo}-…`,
  `apps/crossplane/scaleway-state-credentials`, `apps/crossplane/openbao-managed-tfvars`.
  Untouched here. Decide whether to delete them.
- **Firefly previews**: a per-PR preview runs in its own namespace, which cannot be
  listed in `consumers`. They need either a wider rule for preview namespaces or
  to stay on the old store until previews are reworked.
