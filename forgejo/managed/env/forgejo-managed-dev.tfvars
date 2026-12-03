# Non-secret configuration of the forgejo-managed root. The forgejo-admin password
# and the GitHub token arrive as TF_VAR_forgejo_admin_password and TF_VAR_github_token.

# Mirrors of IntegratedDynamic on GitHub. private = the GitHub visibility.
repos = {
  "gitops"                 = { private = false }
  "infrastructure"         = { private = false }
  "roadmap"                = { private = true }
  "service-claude-worker"  = { private = false }
  "claude-stuff"           = { private = false }
  "service-claude-remote"  = { private = false }
  "website"                = { private = true }
  "orchestration"          = { private = true }
  "admin"                  = { private = false }
  "NicolasSettings"        = { private = false }
}
