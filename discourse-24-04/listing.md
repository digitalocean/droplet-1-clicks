# Discourse

OS Ubuntu 24.04

Discourse is the 100% open-source discussion platform built for the next decade of the Internet. It allows for a high level of customizability via its plugin architecture and its theming system.

**Minimum:** 2 GB RAM recommended.

## Before you deploy your first Discourse Droplet

### Get a domain name

Use the [DNS quickstart](https://docs.digitalocean.com/products/networking/dns/getting-started/) to point a domain or subdomain at your Droplet. You can also claim a free `*.discourse.diy` subdomain during setup via Discourse ID.

### SMTP (optional at install)

SMTP credentials (for example from Mailgun, SendGrid, or SparkPost) are recommended for production mail (digests, notifications, password resets). You can **skip SMTP during setup** and sign in with **Discourse ID** instead; add SMTP later in Admin → Email if you need outbound mail.

DigitalOcean blocks outbound port 25 by default — use a transactional provider on an allowed port (for example 587 or 2525).

## Software Included

| Package | Version | License |
|---------|---------|---------|
| Discourse | Hub `latest` resolved at image bake into `/var/lib/digitalocean/application.info` | GPL 2 |
| Docker CE | `docker-ce` from Docker apt (`stable`) | Apache 2 |
| NGINX (in container) | as shipped by Discourse Docker | Custom |

## Getting started after deploying Discourse

On first SSH login (or Droplet console), the Discourse installation script runs. After you press Enter, the wizard may create swap if the Droplet has less than 2 GB RAM (2 GB+ is recommended).

The current installer prompts, in order:

1. **Admin email address(es)** — accounts that will have admin rights when they sign in.
2. **Hostname** — your own domain (DNS A record pointed at the Droplet), or a free `discourse.diy` subdomain via Discourse ID.
3. **SMTP** — enter relay credentials, or **skip** to enable Discourse ID login (password/local signup is disabled when SMTP is skipped).

Let's Encrypt TLS is provisioned automatically. The installer no longer asks for a Let's Encrypt notice email or a Maxmind license key.

Setup takes roughly 10–15 minutes. When it finishes, open your Discourse hostname in a browser:

- **If you configured SMTP:** complete admin signup for the email you entered (confirm via the activation email).
- **If you skipped SMTP:** use **Login with Discourse ID** with the **same admin email** you entered in the wizard. There is no Register button and password login will not work until you configure SMTP and re-enable local logins.

HTTPS in the Discourse container uses HTTP/1.1 only (HTTP/2 disabled) for CVE-2026-123007 mitigation.

### Firewall Configuration

UFW is pre-configured with the following ports:

- **22** (SSH) — rate-limited
- **80** (HTTP)
- **443** (HTTPS)

Docker-published ports are filtered via DOCKER-USER. Discourse publishes `80:80` and `443:443`, so the matching `ufw route allow` rules use container ports **80** and **443**. Extra `-p` / compose publishes need a route allow on the **container** port (or bind `127.0.0.1:<host>:<container>`), for example:

```bash
ufw route allow proto tcp from any to any port 6379 comment 'Custom Redis'
```

## Support

- [Discourse Meta](https://meta.discourse.org/)
- [DigitalOcean Marketplace Discourse](https://do.co/3dmapBw)
