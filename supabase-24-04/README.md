# Supabase 1-Click

Deploy self-hosted Supabase on Ubuntu 24.04 with Docker Compose and Nginx. By default Postgres runs as the local `db` container. When you select **Add a Database** at create time, Supabase is configured to use DigitalOcean Managed PostgreSQL instead.

## Getting Started

1. Select the Supabase 1-Click from the DigitalOcean Marketplace
2. Choose a Droplet size and region (2GB RAM minimum recommended)
3. Optionally select **Add a Database** to provision Managed PostgreSQL (see below)
4. Create the Droplet and SSH in as `root`

On first boot, the Supabase Docker stack starts automatically and Nginx proxies to Kong. Host nginx is upgraded from nginx.org (≥1.31.9) and custom-domain TLS uses HTTP/1.1 only; Kong is configured without HTTP/2 to mitigate [CVE-2026-123007](https://nginx.org/en/security_advisories.html). UFW allows SSH/HTTP/HTTPS; Docker-published ports are filtered via DOCKER-USER (MP-9247 / MP-9297). Kong and the pooler stay on `127.0.0.1` via `docker-compose.override.yml` (MP-9240).

**Supabase Studio / API:**

- **URL:** `http://your-droplet-ip`
- **Dashboard username/password:** stored in `/root/.digitalocean_passwords`

## Using a DigitalOcean Managed Database (Optional)

When creating your Supabase Droplet, you can select **Add a Database** to provision a DigitalOcean Managed PostgreSQL database at the same time. Managed databases give you easy backups, connection pools, and metrics.

### Marketplace Vendor Portal (required for predeploy)

**Add a Database** only appears if PostgreSQL is enabled for this 1-Click in the Vendor Portal. Image scripts cannot turn that UI on by themselves.

Before customers can use DBaaS with this app:

1. Open the [Vendor Portal](https://cloud.digitalocean.com/vendorportal)
2. Edit the Supabase Droplet 1-Click listing
3. Enable the **PostgreSQL** managed database (predeploy) option
4. Save and publish/update the listing

Until that is done, droplets will not receive `/root/.digitalocean_dbaas_credentials` and the DBaaS first-boot path will not run.

### What happens when you add a database

When you choose this option during Droplet creation, DigitalOcean:

1. Provisions a Managed PostgreSQL cluster in the same region as your Droplet
2. Passes connection credentials to your Droplet at first boot in `/root/.digitalocean_dbaas_credentials`

During first-boot setup, the Droplet automatically:

1. Waits for the PostgreSQL cluster to become available (up to a few minutes)
2. Points Supabase `.env` / Compose at Managed Postgres (and disables the local `db` container)
3. Bootstraps Supabase roles and schemas on the managed database (`auth`, `storage`, `_supabase`, etc.)
4. Enables TLS for auth/storage/realtime via `docker-compose.dbaas.yml` (analytics/Logflare overlay only when that service still exists upstream)
5. Saves connection details in `/root/.digitalocean_passwords` and `DATABASE_URL` in `/etc/environment`

Required roles/schemas (`supabase_admin`, `authenticator`, `auth`/`storage`, `_supabase` / `_analytics` / `_supavisor`, JWT settings) are created with **fail-fast** checks. Optional `webhooks.sql` (needs `pg_net`) is best-effort.

When bumping `application_version` in `template.json`, re-test the DBaaS compose edit (local `db` service removal must keep `vector`) against the new upstream `docker-compose.yml`.

### Security: Trusted Sources

Your Droplet is not automatically added to the Managed Database's trusted sources. Add your Droplet's public IP under **Settings → Trusted Sources** in the [control panel](https://cloud.digitalocean.com/databases) **before or right after create**.

If the Droplet cannot reach Managed Postgres within ~5 minutes on first boot, DBaaS setup **aborts** (it will not rewire Supabase to an unreachable DB). Check `/var/log/one_click_setup.log`, add Trusted Sources, then re-run:

```bash
/var/lib/digitalocean/setup-dbaas.sh
cd /srv/supabase/supabase/docker
docker compose -f docker-compose.yml -f docker-compose.override.yml -f docker-compose.dbaas.yml up -d --force-recreate
```

Use `--force-recreate` so already-running Studio/meta pick up rewritten `POSTGRES_*` (plain `up -d` can leave stale env). Kong (`8000`/`8443`) and the pooler stay on `127.0.0.1` via `docker-compose.override.yml` (MP-9240). Bare `docker compose up -d` auto-loads it; when using `-f`, always list `docker-compose.override.yml` too. Nginx on 80/443 remains the public entrypoint.

### Connection limits

DigitalOcean Managed Postgres allows about **25 connections per 1GB RAM** (minus 3 reserved for maintenance). The Supabase stack opens many pools (Supavisor, PostgREST, Auth, Storage, Realtime, Logflare). On first boot with DBaaS, this 1-Click lowers pool sizes so a small Marketplace DB can start. Prefer a **2GB+** Managed Database for production; if you see `remaining connection slots are reserved for roles with the SUPERUSER attribute`, resize the DB or lower `POOLER_DEFAULT_POOL_SIZE` in `/srv/supabase/supabase/docker/.env` and `docker compose … up -d --force-recreate` (include override + dbaas `-f` list when Managed DB is in use).

### TLS to Managed Postgres

Compose connection URLs are patched with `sslmode=require`. Auth/Realtime/Meta use service SSL flags (`GOTRUE_DB_SSLMODE`, `DB_SSL`, `PGSSLMODE` / `PG_META_DB_SSL_MODE`). Studio has no `POSTGRES_SSL` in this pin, so the DBaaS overlay sets Studio `POSTGRES_DB=${POSTGRES_DB}?sslmode=require`, uses `supabase_admin` for read/write and read-only, and injects a URI-encoded `POSTGRES_PASSWORD` (`STUDIO_POSTGRES_PASSWORD_URI`). Storage relies on the same `DATABASE_URL` SSL query param — **not** `NODE_TLS_REJECT_UNAUTHORIZED=0`.

### Modifying database settings later

- **Managed DB credentials:** `/root/.digitalocean_dbaas_credentials` and `/root/.digitalocean_passwords` (`POSTGRES_*`, `DATABASE_URL`)
- **Supabase stack env:** `/srv/supabase/supabase/docker/.env`
- **Password rotation:** If you change managed DB credentials in the control panel, update `/root/.digitalocean_passwords`, `/etc/environment`, and `/srv/supabase/supabase/docker/.env` to match, then recreate so containers pick up new `POSTGRES_*`:
  `cd /srv/supabase/supabase/docker && docker compose -f docker-compose.yml -f docker-compose.override.yml -f docker-compose.dbaas.yml up -d --force-recreate`
  (`docker compose restart` keeps stale env.)

## File Locations

- **Supabase stack:** `/srv/supabase/supabase/docker`
- **Passwords and keys:** `/root/.digitalocean_passwords`
- **Managed DB credentials (when used):** `/root/.digitalocean_dbaas_credentials`
- **SSL / domain setup:** `/var/supabase/supabase-setup.sh`
- **Setup log:** `/var/log/one_click_setup.log`

## Additional Resources

- Marketplace listing: https://marketplace.digitalocean.com/apps/supabase
- Supabase self-hosting docs: https://supabase.com/docs/guides/self-hosting/docker
