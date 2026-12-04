# PocketBase Packer scripts for Cloud Marketplace Image

This directory contains scripts used to create a Marketplace 1-Click image for PocketBase on Ubuntu 24.04.

### Building the image

First, install Packer. On a Mac:

```
brew install packer
```

Build from the repo root. Pass the PocketBase version with `-var application_version`, for example `0.40.6`:

```
packer build -var application_version=0.40.6 pocketbase-24-04/template.json
```

Once complete, Packer has created a new snapshot in your account that you can use to create a Droplet running that version of PocketBase.

### First login (superuser)

PocketBase 0.23+ does not show a web signup page. After creating a Droplet, SSH in and create the first superuser, then open the admin UI at the Droplet's IP address in your browser (`http://your-droplet-ip/_/`).

```
cd /opt/pocketbase
sudo -u pocketbase ./pocketbase superuser upsert YOUR_EMAIL@example.com 'YOUR_STRONG_PASSWORD'
```

Alternatively, use the one-time installer URL from `journalctl -u pocketbase -b --no-pager | grep -i pbinstal` and open it through Caddy on port 80 (not port 8090).

HTTPS is not enabled by default. For a custom domain with automatic HTTPS, replace `:80` in `/etc/caddy/Caddyfile` with your domain name, then `systemctl reload caddy`.

Note:

You will need a DigitalOcean personal access token set as:

```
export DIGITALOCEAN_API_TOKEN=dop_your-token
```
