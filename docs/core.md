# What a core is

A **core** is defined by its *functional prerequisites*: the functions a blank
Kubernetes cluster needs to boot, get its secrets, run its applications and
survive being torn down. It is not defined by the tools that provide them.

The tools listed below are today's configuration choices, not the definition.
Another core can meet the same prerequisites differently: a dev environment
could run OpenBao with `--dev` and drop the AWS KMS dependency, and still be a
valid core. The code will be refactored; this split stays true.

The infrastructure (cloud, today) carries these functions. In this repo, its
cloud side is a Terragrunt core under `live/core/<core>/` (see
[`live/README.md`](../live/README.md)); the in-cluster side is deployed from the
`gitops` repo.

## Essential: the cluster cannot work without it

| Function | Why it is essential | Today |
|---|---|---|
| GitOps runner | Deploys everything else, the core included, from git. | Argo CD (`10-cluster`, `gitops`) |
| Secret manager | Holds every secret; nothing else starts without its credentials. | OpenBao (`11-secrets`), auto-unsealed by AWS KMS (`02-encryption`) |
| Secret delivery | Turns secrets into Kubernetes `Secret`s the workloads read. | External Secrets Operator |
| Backup and restore | The cluster is disposable: state is restored at boot, then backed up on a schedule. | Velero, on S3 (`03-storage`) |
| Public ingress | Receives and routes incoming public traffic, with TLS. | Gateway (Envoy Gateway, cert-manager) behind a Scaleway load balancer |
| DNS | Points the public names at the cluster's endpoint. | external-dns, with a scoped Scaleway identity (`05-dns`) |
| Infrastructure as code, in-cluster | Applies the Terraform that secures the cluster and configures part of its tools (OpenBao policies, SSO, Grafana). | Crossplane, running OpenTofu Workspaces (`*/managed` roots) |
| Container registry | Hosts the images the cluster runs; its blobs outlive the cluster on S3. | Harbor (`03-storage` bucket) |

## Desirable: wanted, not technically required

| Function | Why it is not required | Today |
|---|---|---|
| Monitoring | The cluster runs without it; you only lose visibility. | kube-prometheus-stack, Loki, Tempo, Alloy, Grafana (`monitoring-apps`, `12-monitoring`) |
| Human access (SSO) | Workloads run without it; only human logins to the UIs are lost. | authentik (`14-sso`) |
| Private network access | Remote access for people and CI debugging; the cluster does not depend on it. | headscale, WireGuard (`04-vpn`) |
| Event-driven autoscaling | Deployments run at their own replica count without it. | KEDA |
