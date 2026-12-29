# Plausible Analytics 1-Click Application

Deploy [Plausible Analytics](https://plausible.io) Community Edition — lightweight, privacy-friendly web analytics you self-host.

## System Components

| Component | Details |
|-----------|---------|
| Ubuntu | 24.04 LTS |
| Docker | Container runtime (`docker.io` + Compose) |
| Plausible | Community Edition `v3.2.1` under `/docker/plausible` |
| Caddy | Reverse proxy with automatic shortlived / Let's Encrypt TLS |
| UFW | Firewall (SSH 22, HTTP 80, HTTPS 443); Docker publishes filtered via DOCKER-USER |
| fail2ban | SSH brute-force protection |

## System Requirements

This 1-Click defaults to a **2 vCPU / 4 GB** Droplet (`s-2vcpu-4gb`).

## Getting Started

1. **Create a Droplet** from this 1-Click image and attach an SSH key.
2. **SSH in as root** and finish setup via `/root/plausible-setup.sh` (IP HTTPS or custom domain).
3. **Open** `https://your-droplet-ip/register` and create the first account (admin). Further registrations are invite-only.

Plausible listens on `127.0.0.1:8000` only. Public access is through Caddy on ports 80/443 after setup.

Docker-published ports are filtered via DOCKER-USER. Extra `-p` / compose publishes need `ufw route allow` on the **container** port (or bind `127.0.0.1:<host>:<container>` / use a Cloud Firewall). Example for a custom app published as `3000:3000`:

```bash
ufw route allow proto tcp from any to any port 3000 comment 'Custom App'
```

### Custom Domain (Recommended)

1. Create a DNS A record pointing your domain to the Droplet IP.
2. SSH in and run:

```bash
sudo /opt/setup-plausible-domain.sh
```

3. Visit `https://your-domain` — Caddy obtains a certificate automatically.

## Managing Plausible

```bash
/opt/status-plausible.sh
/opt/start-plausible.sh
/opt/stop-plausible.sh
/opt/restart-plausible.sh
/opt/setup-plausible-domain.sh
```

## Support

- [Plausible self-hosting docs](https://plausible.io/docs/self-hosting)
- [Community Edition](https://github.com/plausible/community-edition)
- [DigitalOcean Community](https://www.digitalocean.com/community)
