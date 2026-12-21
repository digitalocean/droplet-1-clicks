# Apache Superset 1-Click Droplet Builder

Packer builder for an Ubuntu 24.04 DigitalOcean Marketplace image that runs Apache Superset.

## Overview

Superset runs from a local Docker image. At Packer build time, `scripts/010-superset.sh` resolves the linux/amd64 digest for `apache/superset:${application_version}` from Docker Hub, fetches `Flask-Caching` / `psycopg2-binary` pins from that Superset tag’s `requirements/base.txt` and `pyproject.toml` (via `/opt/superset/lib.sh`), and builds `/opt/superset/Dockerfile` with those `--build-arg` values. The default `application_version` in `template.json` is `6.1.0`. The container listens on `127.0.0.1:8088`. Caddy publishes HTTPS with a Let's Encrypt short-lived certificate.

Metadata starts on local PostgreSQL 16 (database `superset`). When `/root/.digitalocean_dbaas_credentials` contains `db_protocol="postgresql"`, first boot waits up to 10 minutes and, after setup succeeds, points `SUPERSET__SQLALCHEMY_DATABASE_URI` at that cluster. Analytics databases are not pre-provisioned; users add them in the Superset UI.

The admin password is generated on first boot. The MOTD prints it only after `/var/lib/superset/setup-complete` exists.

## Directory Structure

```
superset-24-04/
├── template.json
├── README.md
├── listing.md
├── scripts/
│   ├── 010-superset.sh
│   └── 014-ufw-superset.sh
└── files/
    ├── etc/
    │   ├── caddy/Caddyfile.tmp
    │   ├── docker/daemon.json
    │   ├── superset/superset_config.py
    │   ├── systemd/system/superset.service
    │   └── update-motd.d/99-one-click
    ├── opt/
    │   ├── bootstrap-superset.sh
    │   ├── start-superset.sh
    │   ├── stop-superset.sh
    │   ├── restart-superset.sh
    │   ├── status-superset.sh
    │   ├── update-superset.sh
    │   ├── setup-superset-domain.sh
    │   └── superset/
    │       ├── Dockerfile
    │       ├── lib.sh
    │       └── postgres/listen.conf
    └── var/lib/
        ├── cloud/scripts/per-instance/001_onboot
        └── digitalocean/
            ├── setup-dbaas.sh
            └── finish-setup.sh
```

## Pins

| Component | Pin |
|-----------|-----|
| Application version | `application_version` in `template.json` (default `6.1.0`; override with Packer `-var`) |
| Base image linux/amd64 digest (`FROM`) | Resolved at Packer build from Docker Hub for `apache/superset:${application_version}` — not hard-coded |
| Flask-Caching | Resolved from `apache/superset@${application_version}` `requirements/base.txt` |
| psycopg2-binary | Resolved from `apache/superset@${application_version}` `pyproject.toml` (`postgres` extra) |
| Builder size | `s-4vcpu-8gb` (product minimum is 8 GB RAM) |

## Build Requirements

1. Packer: https://www.packer.io/downloads
2. A DigitalOcean API token with write access

```bash
export DIGITALOCEAN_API_TOKEN="your_api_token_here"
```

From the repository root, after the DigitalOcean Packer plugin is installed (see the root README):

```bash
make validate-superset-24-04
make build-superset-24-04
```

## What Gets Installed

- Docker Engine and the locally built `superset-local:<application_version>` image
- PostgreSQL 16, listening on the Docker bridge gateway, with UFW allowing port 5432 only on `docker0`
- systemd drop-in `postgresql@16-main.service.d/after-docker.conf` so Postgres starts after `docker.service` on reboot (MP-9352)
- Caddy, enabled on first boot
- fail2ban
- UFW (`scripts/014-ufw-superset.sh`): SSH, HTTP, HTTPS, and PostgreSQL on `docker0` only; Docker publishes filtered via DOCKER-USER

No admin password, metadata password, or secret key is created during the Packer build.

## First Boot

`/var/lib/cloud/scripts/per-instance/001_onboot` prepares the Droplet, then removes the SSH `ForceCommand` lock even if setup fails.

1. `/opt/bootstrap-superset.sh` starts local PostgreSQL 16, creates database `superset`, and points Caddy at the droplet public IP
2. Exports `PASSWORD`, then runs `bash /var/lib/digitalocean/setup-dbaas.sh` (it is not sourced)
3. That script reads `/root/.digitalocean_dbaas_credentials` only when `db_protocol` is `postgresql`, waits at most 10 minutes for `pg_isready`, and on timeout, incomplete credentials, or a non-numeric port writes `local` to `/var/lib/digitalocean/superset-metadata-db` and exits 0. A missing `/etc/superset/superset.env` still exits non-zero. Add the Droplet’s public IP to the Managed Postgres cluster’s Trusted Sources first. The Droplet is not added automatically. If the banner still says Superset is on local PostgreSQL, re-run `/var/lib/cloud/scripts/per-instance/001_onboot`
4. When the local `superset` database already has Superset tables, it dumps that database and restores it into the managed metadata database before changing the URI. If that copy fails, the state file stays `local` and local PostgreSQL is not stopped. On success it locks down `CONNECT` on the metadata database when no other login role exists, writes the admin URI to `SUPERSET__SQLALCHEMY_DATABASE_URI` with `sslmode=require`, deletes `/etc/superset/dbaas.vars`, and runs `finish-setup.sh`. It then stops and disables local PostgreSQL, leaving the cluster installed, and writes `managed`. A failed switch restores the local URI and writes `local`. If setup already completed on local Postgres and managed credentials are present, a later run of this script calls `setup-dbaas.sh` only. It does not run `bootstrap-superset.sh` again.
5. If the state file is not `managed`, `finish-setup.sh` runs against local PostgreSQL
6. Starts Superset and creates `/var/lib/superset/setup-complete` only after `http://127.0.0.1:8088/health` succeeds

A non-zero exit from `setup-dbaas.sh` does not start Superset. Re-run `/var/lib/cloud/scripts/per-instance/001_onboot` if the first attempt fails. Existing secret files are reused. The MOTD shows managed host, database, user, and password only when the state file is `managed`. If credentials exist and the state file is not `managed`, it says Superset is still on local PostgreSQL.

## Updating Superset on a Droplet

```bash
/opt/update-superset.sh              # latest stable apache/superset tag
/opt/update-superset.sh 6.1.0        # exact version
/opt/update-superset.sh --list
/opt/update-superset.sh --rollback
```

The helper builds `superset-local:<version>` from `apache/superset:<version>`, runs `superset db upgrade`, updates `/etc/superset/version` and `application.info`, and restarts the service. The Packer image remains digest-pinned for reproducible Marketplace builds; in-place upgrades use tags.

## Smoke Test

- `make validate-superset-24-04`
- Packer build completes without an interactive prompt
- After first boot, `https://<droplet-ip>` reaches Superset
- MOTD shows the admin password only when `/var/lib/superset/setup-complete` exists
- `systemctl status superset` and `systemctl status caddy` are active
- `ufw status` shows 22, 80, and 443, and PostgreSQL only on `docker0`
- `# BEGIN UFW AND DOCKER` is present in `/etc/ufw/after.rules`; MOTD mentions DOCKER-USER
- Port 8088 is not reachable on the public interface
- After a reboot, `postgresql@16-main` and `superset` are active; `/health` and `/login/` return HTTP 200 (not 502)
- A second Droplet from the same snapshot gets a different admin password
- `/opt/update-superset.sh --list` works; optional pin install e.g. `/opt/update-superset.sh 6.1.0`
