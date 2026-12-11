# Temporal 1-Click Droplet Builder

Packer builder for the DigitalOcean Marketplace Temporal 1-Click (Ubuntu 24.04).

## Overview

The image installs Docker and Docker Compose, clones `temporalio/temporal-server-operations` `compose/` into `/srv/temporal`, and overlays the DigitalOcean compose file and mTLS helpers.

At build time, `010-clone-temporal-ops.sh` resolves `temporal-server-operations` `main` to a commit SHA, shallow-fetches **that SHA**, and fails closed unless `compose/.env` `TEMPORAL_VERSION` is semver and `setup-postgres-es.sh` exists. The resolved SHA is stored in `/var/lib/digitalocean/temporal-ops.ref` and `application.info`.

Packer `application_version` is `latest`; `scripts/020-application-tag.sh` writes the concrete `.env` version into `/var/lib/digitalocean/application.info`.

The stack does not start during the Packer build. On first boot, `001_onboot` generates per-droplet credentials, runs `gen-ca.sh`, and starts `temporal.service` (which runs `start-temporal.sh`). The service is enabled to start on every reboot.

## Directory Structure

```
temporal-24-04/
├── template.json
├── README.md
├── listing.md
├── scripts/
│   ├── 010-clone-temporal-ops.sh
│   ├── 011-temporal.sh
│   ├── 014-ufw-temporal.sh
│   └── 020-application-tag.sh
└── files/
    ├── etc/
    │   ├── systemd/system/temporal.service
    │   └── update-motd.d/99-one-click
    ├── srv/temporal/
    │   ├── docker-compose.yml
    │   ├── gen-ca.sh
    │   ├── start-temporal.sh
    │   └── scripts/
    └── var/lib/cloud/scripts/per-instance/001_onboot
```

## Build

```bash
export DIGITALOCEAN_API_TOKEN=...

packer build -force -on-error=cleanup -parallel-builds=1 \
  -var do_api_token="$DIGITALOCEAN_API_TOKEN" \
  temporal-24-04/template.json
```

## Runtime paths

| Path | Role |
|------|------|
| `/srv/temporal` | Compose project |
| `/srv/temporal/.env` | Image pins, including `TEMPORAL_VERSION` |
| `/srv/temporal/certs/public` | Public certs mounted read-only to containers |
| `/srv/temporal/certs/private` | Leaf private keys (group-readable for gid 1000 only) |
| `/srv/temporal/secrets` | CA signing key (not mounted to containers) |
| `/root/.digitalocean_passwords` | Per-droplet Postgres password |
| `/var/lib/digitalocean/application.info` | Tagged server version + ops commit |
| `/var/lib/digitalocean/temporal-ops.ref` | Exact `temporal-server-operations` commit used at build |
