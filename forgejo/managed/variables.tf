variable "forgejo_url" {
  type        = string
  description = "Forgejo API base URL. Defaults to the in-cluster Service: the Workspace pod runs in the cluster, and the public route is behind authentik's forward-auth."
  default     = "http://forgejo-http.forgejo.svc:3000"
}

variable "forgejo_admin_password" {
  type        = string
  sensitive   = true
  description = "Password of the forgejo-admin account (secret forgejo-admin, key password). Supplied as TF_VAR_forgejo_admin_password, never committed."
}

variable "github_token" {
  type        = string
  sensitive   = true
  description = "Read-only GitHub token (fine-grained, Contents and Metadata read) used by the pull mirrors to clone from GitHub (OpenBao kv/apps/forgejo-mirror/github, key token). Supplied as TF_VAR_github_token, never committed."
}

variable "github_org" {
  type        = string
  description = "GitHub organization the mirrors are cloned from."
  default     = "IntegratedDynamic"
}

variable "mirror_org" {
  type        = string
  description = "Forgejo organization that owns the mirrors."
  default     = "github-mirror"
}

variable "mirror_interval" {
  type        = string
  description = "How often Forgejo pulls each mirror from GitHub."
  default     = "1h0m0s"
}

variable "repos" {
  type = map(object({
    private = bool
  }))
  description = "GitHub repositories to mirror, by name. private mirrors the GitHub visibility: a private GitHub repo stays private in Forgejo."
}

variable "owner_user" {
  type        = string
  description = "Forgejo account (its login comes from authentik, OIDC) made owner of the mirror organization."
  default     = "nbrieussel"
}
