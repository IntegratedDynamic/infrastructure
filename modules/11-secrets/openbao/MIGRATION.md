# One secret, one path: `kv/apps/<name>`

A secret exists once. Who reads it is its `consumers` list (namespaces), and
that list is enforced.

## Who can read what

- The cluster-wide `ClusterSecretStore openbao` (gitops `secrets-sync`) holds no
  identity of its own. For each `ExternalSecret` / `PushSecret`, ESO logs in with
  the `default` ServiceAccount of that object's namespace, on the `apps` role.
- The role grants nothing. `managed/secrets.tf` declares, for each consumer
  namespace, an identity entity (alias `<namespace>/default`) carrying the policy
  `ns-<namespace>`: exactly the secrets that list it.
- A namespace missing from `consumers` gets a 403. Nothing to create in the
  namespaces themselves.

## Adding a consumer

- A catalog secret: add the namespace to its `consumers` (`mise run secret`).
- A secret of `managed/main.tf` or an `eso-generated` one: `local.other_consumers`
  in `managed/secrets.tf`; a namespace that writes it back also in `local.writers`.

## Limits

- Rights are per namespace, not per ServiceAccount: any pod holding the `default`
  token of a consumer namespace can read that namespace's secrets in OpenBao. A
  pod that runs untrusted code must set `automountServiceAccountToken: false`.
- Whoever can create a namespace named like a consumer gets its rights.
- Crossplane's `provider-opentofu` (policy `terraform`) reads all of `kv/apps/*`.
- Firefly previews run in per-PR namespaces, which cannot be listed: they
  generate their own passwords and read nothing from OpenBao.

## Left over

`kagent`, `service-claude-remote` and `service-claude-worker` still use their own
`SecretStore` (ServiceAccount `eso-<namespace>`, roles in `managed/main.tf`),
bound to the same policies. They can move to the cluster-wide store.
