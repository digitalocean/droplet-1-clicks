# HashiCorp Vault usage

## After HashiCorp Vault is installed

On first boot, Vault is started and initialized as root. Unseal key shares plus the root token are written to `/root/vault-init.txt` with mode `600` (`umask 077`). Copy those values off the Droplet and store them securely; do not leave them on disk long-term.

Vault serves HTTPS using a per-droplet self-signed certificate at:

* `/etc/vault/tls/vault.crt`
* `/etc/vault/tls/vault.key`

Public access to `https://IP:8200` is blocked by UFW until `vault operator init` succeeds. Your browser will warn about the certificate until you replace it. Certbot and nginx alone do **not** change Vault’s TLS listener. To use a trusted certificate, install one (Certbot is preinstalled), copy the full chain and private key over those paths (readable by the `vault` user), then run `systemctl restart vault`.

Marketplace team strongly recommends using your domain name and a trusted certificate for production use.

## Useful links

* [Configure Vault](https://www.digitalocean.com/community/tutorials/how-to-securely-manage-secrets-with-hashicorp-vault-on-ubuntu-20-04)
* [Using certbot](https://www.digitalocean.com/community/tutorials/how-to-use-certbot-standalone-mode-to-retrieve-let-s-encrypt-ssl-certificates-on-ubuntu-20-04)
