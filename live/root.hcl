# Shared by every unit. A unit is a folder under live/:
#   core/<core>/<name>/    the platform a cluster needs
#   clusters/<name>/       a cluster
# Its state key is that path. See live/README.md.

locals {
  unit  = path_relative_to_include() # "core/main/platform", "clusters/staging"
  group = split("/", local.unit)[0]  # "core" or "clusters"

  # Optional <unit>/instance.hcl: one state per instance of the same unit
  # (only "ephemeral": one per PR).
  instance = read_terragrunt_config("${get_terragrunt_dir()}/instance.hcl", { locals = { name = "" } }).locals.name
  key      = join("/", compact([local.unit, local.instance, "terraform.tfstate"]))
}

terraform {
  # `//` in each unit's `source`: the whole repo is copied into the cache,
  # because modules reference each other by relative path.

  # Never copy local secrets or state into the cache.
  exclude_from_copy = [
    "**/generated", "**/generated/**", # WireGuard private keys
    "**/*.conf",
    "**/*.auto.tfvars",
    "**/*.tfstate*",
  ]

  # The unit's own gitignored overrides (e.g. local.auto.tfvars). A -var-file,
  # so it wins over `inputs`.
  extra_arguments "local_overrides" {
    commands = get_terraform_commands_that_need_vars()
    arguments = [
      for f in fileset(get_terragrunt_dir(), "*.auto.tfvars") : "-var-file=${get_terragrunt_dir()}/${f}"
    ]
  }
}

# A transient network error runs the command again instead of failing the run: an
# apply resumes from its state. Patterns match the error's text on one line.
# Only add errors that a second attempt can fix: a failed wait Job or a timeout
# must stay a failure (the CI job is cut after 45 min).
errors {
  retry "transient" {
    retryable_errors = concat(
      get_default_retryable_errors(), # replaced, not extended, by this block
      [
        # A Helm chart download (GitHub releases answered 618, 2026-12-01).
        "Error locating chart.*failed to fetch",
        # An HTTPS API dropping the connection (a Kapsule API server right after
        # its node pool was created, 2026-12-01).
        "Kubernetes cluster unreachable",
        "\"https://[^\"]+\": +EOF",
        "\"https://[^\"]+\".*connection reset by peer",
        "\"https://[^\"]+\".*TLS handshake timeout",
        # A destroy of the nodes' security group right after the node pool: its
        # servers are still being deleted (2026-12-03).
        "security group .* is linked to one or multiple servers",
      ],
    )
    max_attempts       = 3
    sleep_interval_sec = 30
  }
}

# Two buckets: id-terraform-state-core and id-terraform-state-clusters, declared
# by the core (live/core/main/platform/state-buckets.hcl). The state credentials
# are AWS_ACCESS_KEY_ID / AWS_SECRET_ACCESS_KEY (CLAUDE.md "Setup").
remote_state {
  backend = "s3"

  # Terragrunt must not create or alter the buckets.
  disable_init = true

  generate = {
    path      = "backend.tf"
    if_exists = "overwrite_terragrunt"
  }

  config = {
    bucket  = "id-terraform-state-${local.group}"
    key     = local.key # "core/main/platform/terraform.tfstate"
    region  = "fr-par"
    encrypt = true

    # Scaleway Object Storage as an S3-compatible store, see
    # modules/00-foundation/scaleway/README.md.
    use_lockfile                = true
    use_path_style              = true
    skip_credentials_validation = true
    skip_region_validation      = true
    skip_requesting_account_id  = true
    skip_s3_checksum            = true
    endpoints = {
      s3 = "https://s3.fr-par.scw.cloud"
    }
  }
}
