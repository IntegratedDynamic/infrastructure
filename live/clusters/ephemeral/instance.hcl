# One state per PR, all from the same unit: clusters/ephemeral/pr-<N>/.
# PR_NUMBER is set by .github/workflows/scaleway-ephemeral.yml. The "local"
# default keeps `run --all` parsing every unit without it.
locals {
  name = "pr-${get_env("PR_NUMBER", "local")}"
}
