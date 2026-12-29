# TanStack Start 1-Click

Packer builder for a DigitalOcean Marketplace Droplet running **TanStack Start** on Ubuntu 24.04 with Node.js LTS, npm, Nginx, PM2, and Certbot.

A sample TanStack Start (Nitro) app is installed at `/var/www/app`, runs as the `tanstack` user under PM2 on `127.0.0.1:3000`, and is served by Nginx on port 80.

## Validate

```bash
make validate-tanstack-start-24-04
```

## Build

Requires `DIGITALOCEAN_API_TOKEN` and the DigitalOcean Packer plugin (`packer init` with `plugins.pkr.hcl` at the repo root).

```bash
export DIGITALOCEAN_API_TOKEN=...
make build-tanstack-start-24-04
```

The builder uses a **2 GB** Droplet (`s-1vcpu-2gb`) so `npm run build` for the sample app has enough memory during image creation.

## Variables

| Variable | Purpose |
|----------|---------|
| `application_version` | Pinned `@tanstack/react-start` version |
| `tanstack_cli_version` | Pinned `@tanstack/cli` used to scaffold the sample |
| `pm2_version` | Pinned PM2 global install |
| `node_version` | NodeSource branch (`24.x`) |

## Layout

```
tanstack-start-24-04/
├── template.json
├── listing.md
├── README.md
├── scripts/
│   ├── 011-tanstack-start.sh
│   └── 019-application-tag.sh
└── files/
    ├── etc/nginx/sites-available/default
    ├── etc/update-motd.d/99-one-click
    ├── opt/*-tanstack-start.sh
    ├── opt/tanstack-start-ecosystem.config.cjs
    └── var/lib/cloud/scripts/per-instance/001_onboot
```

## First boot

`001_onboot` generates the `tanstack` user password into `/root/.digitalocean_passwords`, ensures Nginx/PM2 are up, writes `/var/log/one_click_setup.log`, and removes the temporary SSH `ForceCommand` lock.
