# Supabase 1-Click Application

Deploy self-hosted Supabase on Ubuntu 24.04 with Docker Compose and Nginx. Supabase provides Postgres-backed Auth, REST/Realtime APIs, Storage, and Studio. By default the stack uses its local `db` container; with **Add a Database**, Supabase is configured to use Managed PostgreSQL instead.

## Included System Components

- **Ubuntu 24.04 LTS**
- **Docker Engine** and **Docker Compose plugin**
- **Supabase** (pinned release from the image build, currently `v1.26.08`) — Studio, Kong, Auth, PostgREST, Realtime, Storage, and related services
- **PostgreSQL** via the Supabase `db` container (`supabase/postgres`), or DigitalOcean Managed PostgreSQL when **Add a Database** is selected
- **Nginx** reverse proxy from nginx.org mainline (≥1.31.9; ports 80/443 → Kong on `127.0.0.1:8000`; TLS without HTTP/2)
- **Certbot** (Snap) for optional custom-domain TLS
- **UFW** — SSH, HTTP, and HTTPS (public surface); Docker publishes filtered via DOCKER-USER. Kong (`8000`/`8443`) and Supavisor/pooler are published on `127.0.0.1` only
- **postgresql-client** — used on first boot when a Managed Database is attached

## System Requirements

| Use Case | RAM | CPU | Storage |
|----------|-----|-----|---------|
| Minimum | 2 GB | 1 vCPU | 25 GB |
| Recommended | 4 GB+ | 2 vCPU | 50 GB+ |

## Getting Started

### 1. Deploy the Droplet

1. Select the Supabase 1-Click from the DigitalOcean Marketplace
2. Choose a Droplet size (2 GB RAM minimum recommended)
3. Optionally select **Add a Database** to provision Managed PostgreSQL (see below)
4. Add your SSH key and create the Droplet

### 2. Access Supabase

1. Open `http://your-droplet-ip` in a browser (Nginx → Kong / Studio)
2. SSH in for credentials:

```bash
ssh root@your-droplet-ip
```

Dashboard username and password are shown in the MOTD and stored in `/root/.digitalocean_passwords`.

### 3. Optional domain / HTTPS

Domain and TLS setup is manual (not prompted on every login). When ready, run:

```bash
/var/supabase/supabase-setup.sh
```

## Managing Supabase

Supabase runs as Docker Compose services under `/srv/supabase/supabase/docker`.

`docker-compose.override.yml` binds Kong/pooler to `127.0.0.1` and is **auto-loaded** by bare `docker compose …` commands. If you pass `-f`, Compose skips auto-override — always include `-f docker-compose.override.yml`, and add `-f docker-compose.dbaas.yml` when Managed DB is in use. Do not delete the override file.

| Action | Local DB | Managed DB (DBaaS) |
|--------|----------|--------------------|
| Start | `cd /srv/supabase/supabase/docker && docker compose up -d` | `cd /srv/supabase/supabase/docker && docker compose -f docker-compose.yml -f docker-compose.override.yml -f docker-compose.dbaas.yml up -d` |
| Stop | `cd /srv/supabase/supabase/docker && docker compose down` | `cd /srv/supabase/supabase/docker && docker compose -f docker-compose.yml -f docker-compose.override.yml -f docker-compose.dbaas.yml down` |
| Restart (reload env) | `cd /srv/supabase/supabase/docker && docker compose up -d --force-recreate` | `cd /srv/supabase/supabase/docker && docker compose -f docker-compose.yml -f docker-compose.override.yml -f docker-compose.dbaas.yml up -d --force-recreate` |
| Status | `cd /srv/supabase/supabase/docker && docker compose ps` | `cd /srv/supabase/supabase/docker && docker compose -f docker-compose.yml -f docker-compose.override.yml -f docker-compose.dbaas.yml ps` |
| Logs | `cd /srv/supabase/supabase/docker && docker compose logs -f` | `cd /srv/supabase/supabase/docker && docker compose -f docker-compose.yml -f docker-compose.override.yml -f docker-compose.dbaas.yml logs -f` |
| Update | `docker compose pull && docker compose up -d --force-recreate` (from compose dir; or bump `application_version` in a new image) | Same `-f` list as Restart (DBaaS), then `pull` / `up -d --force-recreate` |
| Domain TLS | `/var/supabase/supabase-setup.sh` | `/var/supabase/supabase-setup.sh` |

Nginx: `systemctl {start|stop|restart|status} nginx`

### Configuration paths

- Supabase stack: `/srv/supabase/supabase/docker`
- Env / secrets: `/srv/supabase/supabase/docker/.env`
- Passwords: `/root/.digitalocean_passwords`
- Managed DB credentials (when attached): `/root/.digitalocean_dbaas_credentials`
- Domain / TLS helper: `/var/supabase/supabase-setup.sh`
- Setup log: `/var/log/one_click_setup.log`

## Using a DigitalOcean Managed Database (Optional)

When creating the Droplet, select **Add a Database** to provision Managed PostgreSQL for Supabase.

On first boot the Droplet:

1. Waits for the managed cluster (up to a few minutes) and **aborts** if unreachable (e.g. Trusted Sources)
2. Points Supabase at Managed Postgres and removes only the local `db` service (keeps `vector`)
3. Fail-fast bootstraps required roles/schemas (`auth`, `storage`, `_supabase`, etc.) and TLS for auth/storage/realtime (analytics/Logflare overlay only when that service still exists upstream)
4. Saves connection details to `/root/.digitalocean_passwords` and `DATABASE_URL` in `/etc/environment`

Add the Droplet IP under the database cluster’s **Trusted Sources** in the [control panel](https://cloud.digitalocean.com/databases). If the DB is unreachable on first boot, DBaaS setup aborts instead of starting a broken stack — see `/var/log/one_click_setup.log`, then re-run `/var/lib/digitalocean/setup-dbaas.sh` and `docker compose -f docker-compose.yml -f docker-compose.override.yml -f docker-compose.dbaas.yml up -d --force-recreate` (force-recreate so Studio/meta do not keep stale `POSTGRES_*`).

Prefer a **2GB+** Managed Database. Small plans (~25 connections/GB) can be exhausted by the Supabase stack; this 1-Click lowers pool sizes on DBaaS first boot. If you see `remaining connection slots are reserved…`, resize the DB or reduce `POOLER_DEFAULT_POOL_SIZE` in `/srv/supabase/supabase/docker/.env` and `docker compose … up -d --force-recreate` (see table above).

Storage talks to Managed Postgres over TLS via `DATABASE_URL?sslmode=require` (and `PGSSLMODE=require`); this image does **not** set `NODE_TLS_REJECT_UNAUTHORIZED=0`.

**Studio / Table Editor on Managed PG:** this pin’s Studio builds meta connection strings without `POSTGRES_SSL`, and upstream defaults the DB user to `postgres` (password often unsettable by `doadmin`). The DBaaS overlay sets Studio `POSTGRES_DB=${POSTGRES_DB}?sslmode=require`, `POSTGRES_USER_READ_WRITE` / `POSTGRES_USER_READ_ONLY` to `supabase_admin`, and `POSTGRES_PASSWORD` to a URI-encoded copy (`STUDIO_POSTGRES_PASSWORD_URI`) so Table Editor can authenticate over TLS.

## Marketplace release note (Vendor Portal)

Image code alone does **not** show **Add a Database** to customers. Before publishing or updating this 1-Click in the Marketplace:

1. Open the [Vendor Portal](https://cloud.digitalocean.com/vendorportal)
2. Edit the Supabase Droplet 1-Click
3. Enable **PostgreSQL** under managed database / predeploy options
4. Save so create-droplet offers **Add a Database**

Without that checkbox, `/root/.digitalocean_dbaas_credentials` is never injected and DBaaS predeploy will not run.

## Security notes

- Change the Studio dashboard password after first login if needed (value in `/root/.digitalocean_passwords`)
- Prefer restricting SSH (and optionally HTTP/HTTPS) with a Cloud Firewall
- Public entry is nginx on **80/443**. Kong (`8000`/`8443`) and Supavisor/pooler (`5432` / `6543`) are bound to **127.0.0.1** via `docker-compose.override.yml`. Docker-published ports are also filtered via DOCKER-USER (MP-9247). (Pooler host `5432` is fixed; Managed DB uses its own `POSTGRES_PORT` in `.env` for the remote connection.)
- Extra `-p` / compose publishes need `ufw route allow` on the **container** port (or bind `127.0.0.1:<host>:<container>` / use a Cloud Firewall). Example for a custom app published as `8080:8080`:

```bash
ufw route allow proto tcp from any to any port 8080 comment 'Custom App'
```

- To expose the pooler deliberately: add a Cloud Firewall rule for the pooler port, edit `/srv/supabase/supabase/docker/docker-compose.override.yml` to publish on `0.0.0.0` (or a specific interface) instead of `127.0.0.1`, run `ufw route allow proto tcp from any to any port <container-port>`, then recreate with the matching compose command from the table above
- For production, configure a custom domain and TLS via `/var/supabase/supabase-setup.sh` (HTTPS is HTTP/1.1 only; Kong TLS on `:8443` also has HTTP/2 disabled for CVE-2026-123007)
- Rotate default JWT / API secrets in `/srv/supabase/supabase/docker/.env` for production use

## Additional Resources

- Marketplace: https://marketplace.digitalocean.com/apps/supabase
- Supabase self-hosting: https://supabase.com/docs/guides/self-hosting/docker
- Managed Databases: https://docs.digitalocean.com/products/databases/
