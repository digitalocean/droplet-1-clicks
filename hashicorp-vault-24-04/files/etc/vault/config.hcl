storage "raft" {
    path        = "/vault/data"
    node_id     = "node1"
}

listener "tcp" {
  address       = "0.0.0.0:8200"
  tls_cert_file = "/etc/vault/tls/vault.crt"
  tls_key_file  = "/etc/vault/tls/vault.key"
}

disable_mlock   = true
# port 8200 -- rewritten to the droplet IP on first boot
api_addr        = "https://127.0.0.1:8200"
# port 8201
cluster_addr    = "https://127.0.0.1:8201"
ui              = true
