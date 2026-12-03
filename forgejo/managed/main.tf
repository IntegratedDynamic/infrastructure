# GitHub -> Forgejo pull mirrors. Forgejo itself pulls each repo from GitHub over HTTPS
# with the read-only token; nothing is pushed by a script. One organization owns them,
# and nobody writes to them by hand: they are copies of GitHub.

resource "forgejo_organization" "mirror" {
  name        = var.mirror_org
  description = "Read-only mirrors of ${var.github_org} on GitHub. Do not push here."
  visibility  = "limited"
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

# The owner's team of the mirror organization: owner permission on every repository.
# A Forgejo owner team needs every unit set to admin (provider rule).
resource "forgejo_team" "owners" {
  organization_id           = forgejo_organization.mirror.id
  name                      = "owners"
  description               = "Owners of the GitHub mirrors."
  permission                = "owner"
  includes_all_repositories = true
  can_create_org_repo       = true
  units_map = {
    "repo.code"      = "admin"
    "repo.issues"    = "admin"
    "repo.pulls"     = "admin"
    "repo.releases"  = "admin"
    "repo.wiki"      = "admin"
    "repo.projects"  = "admin"
    "repo.packages"  = "admin"
    "repo.actions"   = "admin"
    "repo.ext_wiki"   = "admin"
    "repo.ext_issues" = "admin"
  }
}

resource "forgejo_team_member" "owner" {
  team_id = forgejo_team.owners.id
  user    = var.owner_user
}
