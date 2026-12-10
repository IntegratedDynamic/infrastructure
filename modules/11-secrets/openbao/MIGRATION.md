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

## Secrets outside this model

Single objects under an app's own folder: `apps/crossview/credentials`,
`apps/service-claude-worker/webhook`, `apps/service-claude-remote/grafana`,
`apps/harbor/scaleway-s3-credentials`, `apps/crossplane/scaleway-state-credentials`,
`apps/velero/…`, `apps/monitoring/{thanos,loki,tempo}-…`, and every
`apps/<app>/eso-generated`. They are not in the generated policies: enforcement
will have to move them to this model or grant them.

**Firefly previews** run in a per-PR namespace, which cannot be listed in
`consumers`: enforcement needs a rule for them.
