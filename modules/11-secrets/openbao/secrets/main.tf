# The external secrets of the catalog, one copy per consumer (the logic is
# shared with openbao/managed: ../secret-copies).
module "copies" {
  source = "../secret-copies"

  secrets = var.secrets
}
