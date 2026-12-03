# One output per domain, holding all of that domain's outputs. Read by the
# clusters (live/clusters/cluster.hcl) and by modules/openbao.

output "foundation_aws" {
  value     = module.foundation_aws
  sensitive = true
}

output "state_buckets" {
  value     = module.state_buckets
  sensitive = true
}

output "iam_ci_aws" {
  value     = module.iam_ci_aws
  sensitive = true
}

output "iam_ci_scaleway" {
  value     = module.iam_ci_scaleway
  sensitive = true
}

output "iam_workload" {
  value     = module.iam_workload
  sensitive = true
}

output "encryption" {
  value     = module.encryption
  sensitive = true
}

output "storage" {
  value     = module.storage
  sensitive = true
}

output "vpn_site_to_site" {
  value     = module.vpn_site_to_site
  sensitive = true
}

output "vpn_exit" {
  value     = module.vpn_exit
  sensitive = true
}

output "dns" {
  value     = module.dns
  sensitive = true
}
