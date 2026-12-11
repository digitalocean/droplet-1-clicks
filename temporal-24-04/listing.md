# Temporal 1-Click Application

Deploy [Temporal](https://temporal.io/) — the open-source durable execution platform — on Ubuntu 24.04 with PostgreSQL, Elasticsearch, the Temporal Web UI, and mTLS.

## Included System Components

- **Ubuntu 24.04 LTS**
- **Temporal Server** (`temporalio/server`) — version from `temporal-server-operations` `compose/.env` at image build time
- **Temporal Admin Tools** — schema setup and namespace bootstrap
- **Temporal Web UI** — bound to `127.0.0.1:8080`
- **PostgreSQL** — persistence
- **Elasticsearch** — visibility store
- **Docker Engine + Compose plugin** — stack under `/srv/temporal`
- **UFW** — SSH (rate-limited), Temporal gRPC (7233); DOCKER-USER so only intended Docker publishes are allowed

## System Requirements

| Workload | RAM | CPU | Disk |
|----------|-----|-----|------|
| Minimum | 4 GB | 2 vCPU | 50 GB |
| Recommended | 4 GB | 2 vCPU | 80 GB+ |

This 1-Click defaults to a **2 vCPU / 4 GB** Droplet (Postgres + Elasticsearch + Temporal). Do not use smaller sizes — first boot is unreliable under 4 GB.

## Getting Started

1. Create the Droplet from this 1-Click and attach an SSH key.
2. First boot generates mTLS certs and starts the stack automatically.
3. Open the Web UI through an SSH tunnel, because it listens only on loopback:

```bash
ssh -L 8080:127.0.0.1:8080 root@YOUR_DROPLET_IP
```

Then browse to `http://127.0.0.1:8080`.

4. Connect workers and clients to `YOUR_DROPLET_IP:7233` with mTLS. UFW allows 7233/tcp (INPUT + `ufw route allow` for the Docker publish); access is protected by mTLS. Undeclared Docker `-p` publishes are blocked by DOCKER-USER unless you add a route allow or bind `127.0.0.1`. Certificates are generated on first boot:

   - CA and client cert: `/srv/temporal/certs/public/` (`ca.cert`, `client.pem`)
   - Client key: `/srv/temporal/certs/private/client.key`
   - Client bundle: `/root/temporal-client/client.pfx`

   Clients must present the client cert/key, trust the droplet CA (`ca.cert`, e.g. SDK/CLI `-server-root-ca-cert`), and use server name `do-temporal` (e.g. `-server-name do-temporal`).

Postgres is used only inside the compose network. User `temporal`, password is generated per Droplet and stored in `/root/.digitalocean_passwords` (root-only).

## Start / Stop / Restart / Update

Prefer systemd (it runs the scoped compose wait + namespace bootstrap):

```bash
systemctl status temporal
systemctl restart temporal
systemctl stop temporal
```

Inspect logs/containers:

```bash
cd /srv/temporal
docker compose ps
docker compose logs -f temporal
```

Use `docker compose down` only for teardown/maintenance, not routine stop/start.

Marketplace autoupdate rebuilds the 1-Click image from the current `temporal-server-operations` compose pin. Existing Droplets are not upgraded in place; create a new Droplet from the updated image.
