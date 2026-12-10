# One secret, one path: `kv/apps/<name>`

A secret exists once. Who reads it is its `consumers` list, from which
`managed/` generates one policy per namespace (`ns-<namespace>`) and, for the
namespaces that have no `SecretStore` yet, a Kubernetes auth role of the same
name (ServiceAccount `eso-<namespace>`).

**Rights are generated but not enforced.** The cluster-wide `ClusterSecretStore
openbao` (policy `eso-read`) still reads all of `kv/apps/*` minus its `deny`s.
Enforcement (a `SecretStore` per namespace, then dropping `eso-read`) is a later
change. Only `kagent`, `service-claude-remote` and `service-claude-worker` log in
with their own store today.

## From the per-namespace copies

Three phases, in this order:

1. **infrastructure** writes `kv/apps/<name>` and forgets the copies (they stay in
   OpenBao). The catalog part needs a human `mise run openbao-secrets apply`.
   Then **take a snapshot** (a manual `openbao-snapshot` job): a fresh cluster
   restores it, and the catalog's secrets exist nowhere else.
2. **Readers** switch (gitops, service-claude-remote, service-claude-worker,
   homelab-apps).
3. Once no `ExternalSecret` references an old path: delete the old objects as an
   admin (`bao kv metadata delete`), take a snapshot again, and drop the old
   paths from the hand-written policies of `managed/main.tf`.

| Old path(s) `kv/apps/…` | New path | Reader |
|---|---|---|
| `kagent/openrouter` | `openrouter` | gitops `kagent` |
| `service-claude-remote/claude-remote-github-app` | `claude-remote-github-app` | service-claude-remote |
| `service-claude-worker/claude-worker-github-app` | `claude-worker-github-app` | service-claude-worker |
| `service-claude-worker/claude` | `claude` | service-claude-worker |
| `crossplane-system/authentik-github` | `authentik-github` | gitops `crossplane/config` |
| `crossplane-system/workspace-events-slack` | `workspace-events-slack` | gitops `crossplane/events` |
| `crossplane-system/forgejo-mirror-github` | `forgejo-mirror-github` | gitops `crossplane/config` |
| `crossplane-system/workspace-webhook` | `workspace-webhook` | gitops `crossplane/events` |
| `{monitoring,crossplane-system}/grafana-admin` | `grafana-admin` | gitops `monitoring/grafana-secret`, `crossplane/config` |
| `{external-dns,cert-manager}/scaleway-dns-credentials` | `scaleway-dns-credentials` | gitops `external-dns/secret`, `cert-manager/webhook-secret` |
| `firefly-iii/firefly-credentials` | `firefly-credentials` | homelab-apps `firefly-iii` |
| `{monitoring,crossplane-system}/oidc-grafana` | `oidc-grafana` | gitops `monitoring/grafana-secret`, `crossplane/config` |
| `{crossview,crossplane-system}/oidc-crossview` | `oidc-crossview` | gitops `crossview/secret`, `crossplane/config` |
| `{harbor,crossplane-system}/oidc-harbor` | `oidc-harbor` | gitops `harbor` |
| `{forgejo,crossplane-system}/oidc-forgejo` | `oidc-forgejo` | gitops `forgejo` |
| `crossplane-system/oidc-openbao` | `oidc-openbao` | gitops `crossplane/config` |
| `secrets-sync/github/*` | `github/*` | gitops `secrets-sync/config` |

## Not touched: already a single object

Written under an app's own folder, never copied: `apps/crossview/credentials`,
`apps/service-claude-worker/webhook`, `apps/service-claude-remote/grafana`,
`apps/harbor/scaleway-s3-credentials`, `apps/crossplane/scaleway-state-credentials`,
`apps/velero/…`, `apps/monitoring/{thanos,loki,tempo}-…`, and every
`apps/<app>/eso-generated`. They are not in the generated policies: enforcement
will have to move them to this model or grant them.

**Firefly previews** run in a per-PR namespace, which cannot be listed in
`consumers`: enforcement needs a rule for them.
