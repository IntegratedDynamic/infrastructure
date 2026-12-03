# GitHub -> Forgejo pull mirrors. Forgejo itself pulls each repo from GitHub over HTTPS
# with the read-only token; nothing is pushed by a script. One organization owns them,
# and nobody writes to them by hand: they are copies of GitHub.

resource "forgejo_organization" "mirror" {
  name        = var.mirror_org
  description = "Read-only mirrors of ${var.github_org} on GitHub. Do not push here."
  visibility  = "private"
}

resource "forgejo_repository" "mirror" {
  for_each = var.repos

  owner           = forgejo_organization.mirror.name
  name            = each.key
  private         = each.value.private
  clone_addr      = "https://github.com/${var.github_org}/${each.key}.git"
  auth_token      = var.github_token
  mirror          = true
  mirror_interval = var.mirror_interval
}
