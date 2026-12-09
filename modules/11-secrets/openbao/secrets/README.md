# 11-secrets/openbao/secrets — the external secrets, and who reads them

The catalog of secrets that someone must supply (a Slack token, a GitHub App
key, an API key...): each one is declared **with the namespaces that read it**.
This is the moment of OpenBao you play by hand; the structure (mounts, auth,
policies) is `managed/`, applied by Crossplane.

```yaml
# live/core/main/openbao-secrets/secrets.sops.yaml  (values encrypted)
slack_token:                      # -> kv/apps/<namespace>/slack_token
  consumers: [argo-events, monitoring]     # in clear
  data:
    SLACK_TOKEN: ENC[AES256_GCM,...]       # encrypted
```

One copy is written per consumer. A namespace reads only
`kv/apps/<its own name>/*`, so giving it a secret means writing it there: adding
or removing a consumer is a line here, never a policy. The value is edited once;
every copy follows in the same apply. A secret with no consumer is refused.

## Add or edit a secret

```bash
aws sso login --profile infrastructure     # the KMS key is reached through it
sops live/core/main/openbao-secrets/secrets.sops.yaml
mise run openbao-secrets plan
mise run openbao-secrets apply             # a browser tab opens: authentik login
```

- **Encryption**: SOPS, with the KMS key that auto-unseals OpenBao
  (`02-encryption/aws`), see `/.sops.yaml`. Only values are encrypted: names and
  `consumers` show in a diff. The repo is public: the ciphertext is too, and what
  protects it is access to that key.
- **Login**: OIDC through authentik, role `secrets-writer` (`managed/`): read and
  write on `kv/apps/*`, nothing else. No root token, nothing stored.
- **Removing** a consumer or a secret deletes its copy. That cuts the access, not
  the knowledge: change the value too if it was ever read.
- `eso-generated` is not a name you can use: that object is generated in-cluster.
