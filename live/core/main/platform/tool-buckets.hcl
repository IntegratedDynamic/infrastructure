# Tool buckets of this core, each with its own identity (modules/03-storage/scaleway).

inputs = {
  # Lifecycle defaults are accepted for dev:
  #   retention_days                 = 365
  #   noncurrent_version_expiry_days = 30
  #   cold_storage_enabled           = true
  #   cold_storage_transition_days   = 90

  buckets = {
    backup = {
      bucket_name            = "backup-dev-id"
      identity_app_prefix    = "backup-k8s"
      identity_policy_prefix = "backup-k8s-objects"
      identity_purpose       = "grants pods object read/write on the backup bucket"
      api_key_purpose        = "Backup workload credentials"
      api_key_consumer       = "Consumed via Infisical → ESO → Kubernetes Secret"
    }
    velero = {
      bucket_name            = "backup-velero-dev-id"
      identity_app_prefix    = "backup-velero-k8s"
      identity_policy_prefix = "backup-velero-objects"
      identity_purpose       = "grants pods object read/write on the Velero backup bucket"
      api_key_purpose        = "Velero backup workload credentials"
      api_key_consumer       = "Consumed via OpenBao (kv/apps/velero/scaleway-s3-credentials) → ESO → Kubernetes Secret"
    }
    thanos = {
      bucket_name            = "monitoring-thanos-dev-id"
      identity_app_prefix    = "monitoring-thanos-k8s"
      identity_policy_prefix = "monitoring-thanos-objects"
      identity_purpose       = "grants the Prometheus Thanos sidecar object read/write for TSDB block storage"
      api_key_purpose        = "Thanos sidecar object-storage credentials"
      api_key_consumer       = "Consumed via OpenBao (kv/apps/monitoring/thanos-scaleway-s3-credentials) → ESO → Kubernetes Secret"

      # Short-lived on purpose: this is near-term durability for Prometheus's
      # own TSDB blocks, not long-term queryable history — no Thanos
      # Query/Store Gateway reads this bucket (yet). No need for
      # backup/velero's versioning + 365d + GLACIER treatment; objects just
      # expire and are gone, which is the point (no volume needed, cost
      # savings). cold_storage_enabled must be false here — the module's
      # precondition requires cold_storage_transition_days < retention_days,
      # and the shared 90-day default would fail against a 30-day retention.
      versioning_enabled   = false
      retention_days       = 30
      cold_storage_enabled = false
    }
    loki = {
      bucket_name            = "monitoring-loki-dev-id"
      identity_app_prefix    = "monitoring-loki-k8s"
      identity_policy_prefix = "monitoring-loki-objects"
      identity_purpose       = "grants Loki object read/write for log chunk storage"
      api_key_purpose        = "Loki workload credentials"
      api_key_consumer       = "Consumed via OpenBao (kv/apps/monitoring/loki-scaleway-s3-credentials) → ESO → Kubernetes Secret"

      # Same rolling-expiry shape as thanos above: log chunks age out on their
      # own schedule (Loki's own compactor/retention config, not this bucket),
      # so there's no value in backup/velero's versioning + GLACIER treatment —
      # it would just keep paying to store data Loki itself considers expired.
      # cold_storage_enabled must stay false: the module's precondition needs
      # cold_storage_transition_days < retention_days, and the shared 90-day
      # default would fail against this 1-day retention.
      #
      # 1 day, not 30 (2026-08-15): explicit call, not the module default —
      # matches Loki's own limits_config.retention_period
      # (services/platform/monitoring/loki-chart in the gitops repo, same
      # 24h) and Tempo's below, deliberately near-term-only.
      versioning_enabled   = false
      retention_days       = 1
      cold_storage_enabled = false
    }
    tempo = {
      bucket_name            = "monitoring-tempo-dev-id"
      identity_app_prefix    = "monitoring-tempo-k8s"
      identity_policy_prefix = "monitoring-tempo-objects"
      identity_purpose       = "grants Tempo object read/write for trace block storage"
      api_key_purpose        = "Tempo workload credentials"
      api_key_consumer       = "Consumed via OpenBao (kv/apps/monitoring/tempo-scaleway-s3-credentials) → ESO → Kubernetes Secret"

      # Same reasoning as loki above: trace blocks age out per Tempo's own
      # compactor/retention config, not this bucket's lifecycle rules.
      #
      # 1 day, not 30 (2026-08-15): matches Tempo's own retention (24h,
      # services/platform/monitoring/tempo-chart in the gitops repo).
      versioning_enabled   = false
      retention_days       = 1
      cold_storage_enabled = false
    }
    argo_workflows_logs = {
      bucket_name            = "argo-workflows-logs-dev-id"
      identity_app_prefix    = "argo-workflows-logs-k8s"
      identity_policy_prefix = "argo-workflows-logs-objects"
      identity_purpose       = "grants the Argo Workflows controller object read/write for archived container logs (artifactRepository.archiveLogs)"
      api_key_purpose        = "Argo Workflows log-archive credentials"
      api_key_consumer       = "Consumed via OpenBao (kv/apps/argo-workflows/scaleway-log-archive-credentials) → ESO → Kubernetes Secret"

      # Same rolling-expiry shape as loki/tempo above: archived run logs are a
      # debugging aid (mainly for CronWorkflow runs whose pods already got GC'd
      # by podGC), not a durability target — no need for versioning/GLACIER.
      # 1 day, matching loki/tempo: kept deliberately tight to bound cost —
      # useful for debugging a run and any consecutive retrigger of it, not a
      # backlog to browse days later. No versioning either — Argo's own S3
      # artifact driver does plain unversioned PUT/GET by key, nothing about
      # its integration relies on bucket versioning.
      versioning_enabled   = false
      retention_days       = 1
      cold_storage_enabled = false
    }
    harbor = {
      bucket_name            = "registry-harbor-dev-id"
      identity_app_prefix    = "registry-harbor-k8s"
      identity_policy_prefix = "registry-harbor-objects"
      identity_purpose       = "grants Harbor object read/write for container image blobs"
      api_key_purpose        = "Harbor registry storage credentials"
      api_key_consumer       = "Consumed via OpenBao (kv/apps/harbor/scaleway-s3-credentials) → ESO → Kubernetes Secret"

      # Image blobs are the registry's durable data and must outlive every cluster:
      # no expiry at all (Harbor's own garbage collection deletes what is
      # unreferenced), no versioning (blobs are content-addressed and immutable), no
      # GLACIER (a pull of a cold layer would fail).
      versioning_enabled   = false
      expiration_enabled   = false
      cold_storage_enabled = false
    }
  }
}
