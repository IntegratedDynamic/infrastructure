output "mirrors" {
  description = "Forgejo URL of each mirror, by repository name."
  value       = { for name, r in forgejo_repository.mirror : name => "https://git.staging.scalepack.fr/${var.mirror_org}/${name}" }
}
