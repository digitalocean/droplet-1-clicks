# PocketBase Packer scripts for Cloud Marketplace Image

This directory contains scripts used to create a Marketplace 1-Click image for PocketBase on Ubuntu 24.04.

### Building the image

First, install Packer. On a Mac:

```
brew install packer
```

Build from the repo root. Pass the PocketBase version with `-var application_version`, for example `0.43.0`:

```
packer build -var application_version=0.43.0 pocketbase-24-04/template.json
```

Once complete, Packer has created a new snapshot in your account that you can use to create a Droplet running that version of PocketBase.

### First login (superuser)

After the Droplet boots, create the first superuser, then open the admin UI at `http://your-droplet-ip/_/`.

**Browser installer (copy/paste URL)** — the MOTD prints a ready-to-open link (public IP, port 80 via Caddy). You can also print it with:

```
sudo /opt/pocketbase/installer-url.sh
```

If the token expired (~30 minutes) or no URL is found:

```
sudo systemctl restart pocketbase
sudo /opt/pocketbase/installer-url.sh
```

**CLI (interactive)** — prompts for email, password, and confirmation (password is not echoed):

```
sudo /opt/pocketbase/create-superuser.sh
```

Do not pass the password on the command line; it will end up in shell history.

HTTPS is not enabled by default. For a custom domain with automatic HTTPS, replace `:80` in `/etc/caddy/Caddyfile` with your domain name, then `systemctl reload caddy`.

Note:

You will need a DigitalOcean personal access token set as:

```
export DIGITALOCEAN_API_TOKEN=dop_your-token
```
