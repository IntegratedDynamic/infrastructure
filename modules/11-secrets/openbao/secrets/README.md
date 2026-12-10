# 11-secrets/openbao/secrets — the external secrets, and who reads them

The catalog of secrets that someone must supply (a Slack token, a GitHub App
key, an API key...): each one is declared **with the namespaces that read it**.
This is the moment of OpenBao you play by hand; the structure (mounts, auth,
policies) is `managed/`, applied by Crossplane.

```yaml
# live/core/main/openbao-secrets/secrets.sops.yaml  (values encrypted)
slack_token:                      # -> kv/apps/slack_token
  consumers: [argo-events, monitoring]     # in clear
  data:
    SLACK_TOKEN: ENC[AES256_GCM,...]       # encrypted
```

The secret is written once, at `kv/apps/<name>`. `consumers` do not copy it:
`managed/` reads them from this file (names and consumers are in clear) and
generates one read policy per namespace. Those rights are not enforced yet (see
[`../MIGRATION.md`](../MIGRATION.md)). A secret with no consumer is refused.
Names are shared with the secrets `managed/` mints: a duplicate fails its apply.

## Add or edit a secret

No YAML to write: from the repo root,

```bash
aws sso login --profile infrastructure     # the KMS key is reached through it
mise run secret OPENROUTER_API_KEY kagent openrouter     # <field> <namespaces> <name>
mise run secret SLACK_TOKEN argo-events,monitoring slack # several consumers
mise run secret private-key service-claude-remote credentials < key.pem
mise run secret-rm openrouter                            # remove a secret
mise run openbao-secrets plan
mise run openbao-secrets apply             # a browser tab opens: authentik login
```

The value is asked with a hidden prompt, or read from stdin (a pipe or a
redirect, for a multi-line value); it never appears in the shell history or in
`ps`, and nothing is written in clear on disk. The namespaces you give always
replace the secret's consumers. To edit the file yourself:
`sops live/core/main/openbao-secrets/secrets.sops.yaml`, **from the repo root**
(its path is matched against `/.sops.yaml`).

- **Encryption**: SOPS, with the KMS key that auto-unseals OpenBao
  (`02-encryption/aws`), see `/.sops.yaml`. Only values are encrypted: names and
  `consumers` show in a diff. The repo is public: the ciphertext is too, and what
  protects it is access to that key.
- **Login**: OIDC through authentik, role `secrets-writer` (`managed/`): read and
  write on `kv/apps/*`, nothing else. No root token, nothing stored.
- **Removing** a secret deletes the object; removing a consumer takes it out of
  that namespace's policy. Neither erases what was read: change the value too.
- `eso-generated` is not a name you can use: that object is generated in-cluster.
