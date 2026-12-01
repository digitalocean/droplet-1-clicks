# HashiCorp Vault usage

## After HashiCorp Vault is installed

On first root login, Vault is initialized and the unseal key shares plus root token are written to `/root/vault-init.txt` with mode `600` (`umask 077`). Copy those values off the Droplet and store them securely; do not leave them on disk long-term.

The UI and API are served over HTTPS at `https://IP:8200` using a per-droplet self-signed certificate generated on first boot. Your browser will warn about the certificate until you replace it.

Marketplace team strongly recommends using your domain name and configuring Certbot (it is preinstalled) for a trusted certificate.

Port 8200 is opened in UFW only after `vault operator init` succeeds and Vault reports `initialized`.

## Useful links

* [Configure Vault](https://www.digitalocean.com/community/tutorials/how-to-securely-manage-secrets-with-hashicorp-vault-on-ubuntu-20-04)
* [Using certbot](https://www.digitalocean.com/community/tutorials/how-to-use-certbot-standalone-mode-to-retrieve-let-s-encrypt-ssl-certificates-on-ubuntu-20-04)
