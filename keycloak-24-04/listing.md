# Keycloak

Version 26.8.2 · OS Ubuntu 24.04

Keycloak is a single sign-on solution for web apps and RESTful web services. Keycloak aims to simplify security so that it is easy for application developers to secure the apps and services they have deployed in their organization. Security features that developers normally have to write for themselves are provided out of the box and are easily tailored to the individual requirements of your organization. Keycloak provides customizable user interfaces for login, registration, administration, and account management.

**Minimum:** 2 GB RAM and 2 vCPUs.

## Software Included

Keycloak is pinned by `application_version` in `template.json`. PostgreSQL, Nginx, Certbot, and Docker come from unpinned Ubuntu 24.04 apt — re-check versions on the rebuilt image before Vendor Portal submit.

| Package | Version | License |
|---------|---------|---------|
| Keycloak | 26.8.2 | Apache 2.0 |
| Docker | Ubuntu apt (`docker.io`) | Apache 2.0 |
| PostgreSQL | 16 | PostgreSQL |
| Nginx | Ubuntu apt (`nginx`) | Custom |
| Certbot | Ubuntu apt (`python3-certbot`) | Apache 2 |

## Getting started after deploying Keycloak

After your Droplet is created, access Keycloak over **HTTPS** at `https://your-droplet-ip:8443`. Your browser is likely to show a Privacy Error — this is expected because the 1-Click uses a self-signed certificate until you add a domain and run Certbot. Click **Advanced**, then **Proceed**.

You can also open `http://your-droplet-ip` on port 80; Nginx returns a **302** redirect to `https://your-droplet-ip:8443`.

If you see “Site can’t be reached” or an Nginx 502 Bad Gateway, wait 2–3 minutes for the Docker build and Keycloak startup, then reload. Use a larger Droplet if it still does not load.

### Retrieve login credentials

```bash
ssh root@your-droplet-ip
cat /root/.digitalocean_passwords
```

- `KEYCLOAK_ADMIN_PASSWORD` — log in as `admin`
- `KEYCLOAK_DATABASE_PASSWORD` — PostgreSQL password for Keycloak
- `KEYSTORE_PASSWORD` — HTTPS certificate keystore password

## Adding a domain name

1. Point your domain’s DNS A record at the Droplet IP.
2. Configure Nginx for the domain if needed.
3. Run Certbot:

```bash
certbot --nginx -d your-domain.com
```

## Droplet summary

- UFW allows only SSH (22, rate limited), Nginx (80 and 443; 443 for Certbot/domain HTTPS), and Keycloak HTTPS (**8443**). Management/health (**9000**) binds to `127.0.0.1` and is not public.
- Docker-published ports (`-p` / compose `ports:`) are filtered via **DOCKER-USER**. Extra publishes need `ufw route allow proto tcp from any to any port <container-port>` (or bind `127.0.0.1:…`). Keycloak itself uses `--network=host`, so **8443** is an INPUT allow rather than a route allow.
- Keycloak runs in Docker (`docker logs keycloak`).
- Nginx on port 80 redirects browsers to Keycloak HTTPS on **8443**.
- Passwords appear in the MOTD on SSH login and in `/root/.digitalocean_passwords`.
- Dockerfile: `/var/digitalocean/Dockerfile`.
