# The WireGuard VPN was removed (infra#197). Its six KV secrets are forgotten
# here, not destroyed: the Crossplane Workspace logs in with the `terraform`
# policy, which cannot delete kv/apps/* (403), so a destroy fails and blocks every
# later apply of this root. The objects stay in OpenBao, unused:
#   kv/apps/wireguard/{server-key,peers,confs}
#   kv/apps/wireguard-exit/{server-key,peers,confs}
# Delete them by hand as an admin, then drop this file.

removed {
  from = vault_kv_secret_v2.wireguard_server_key
  lifecycle {
    destroy = false
  }
}

removed {
  from = vault_kv_secret_v2.wireguard_peers
  lifecycle {
    destroy = false
  }
}

removed {
  from = vault_kv_secret_v2.wireguard_confs
  lifecycle {
    destroy = false
  }
}

removed {
  from = vault_kv_secret_v2.wireguard_exit_server_key
  lifecycle {
    destroy = false
  }
}

removed {
  from = vault_kv_secret_v2.wireguard_exit_peers
  lifecycle {
    destroy = false
  }
}

removed {
  from = vault_kv_secret_v2.wireguard_exit_confs
  lifecycle {
    destroy = false
  }
}
