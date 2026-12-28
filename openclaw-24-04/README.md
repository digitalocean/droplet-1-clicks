# OpenClaw 1-Click Droplet Builder

This directory contains the Packer builder configuration for creating an OpenClaw 1-Click DigitalOcean Droplet image.

## Overview

[OpenClaw](https://github.com/openclaw/openclaw) is a self-hosted personal AI assistant and gateway. This builder creates an Ubuntu 24.04 LTS Droplet with OpenClaw pre-installed, the Control UI behind Caddy (shortlived TLS by IP), Docker sandboxes, and optional DigitalOcean Serverless Inference configuration.

## Directory Structure

```
openclaw-24-04/
├── template.json                    # Packer build configuration
├── README.md                        # This file
├── listing.md                       # Marketplace catalog copy
├── scripts/
│   └── openclaw.sh                  # Main installation script
├── files/
│   ├── etc/
│   │   ├── caddy/Caddyfile.tmp      # Shortlived TLS reverse proxy to :18789
│   │   ├── config/                  # Provider / gateway JSON templates
│   │   ├── setup_wizard.sh          # First-login wizard (providers + inference)
│   │   ├── systemd/system/openclaw.service
│   │   └── update-motd.d/99-one-click
│   ├── opt/
│   │   ├── openclaw.env             # Secrets + optional inference env vars
│   │   ├── start-openclaw.sh
│   │   ├── stop-openclaw.sh
│   │   ├── restart-openclaw.sh
│   │   ├── status-openclaw.sh
│   │   ├── update-openclaw.sh
│   │   ├── setup-openclaw-domain.sh
│   │   └── ...                      # CLI, pairing, sandbox, sync helpers
│   ├── usr/local/bin/openclaw       # PATH wrapper → /opt/openclaw-cli.sh
│   └── var/lib/cloud/scripts/per-instance/001_onboot
└── util/                            # Optional clawdbot → OpenClaw migration helpers
```

## Build Requirements

1. **Packer**: https://www.packer.io/downloads
2. **DigitalOcean API Token** with write access

```bash
export DIGITALOCEAN_API_TOKEN="your_api_token_here"
```

## Building the Image

```bash
# From the droplet-1-clicks repo root (after installing the DigitalOcean Packer plugin; see root README)
packer validate openclaw-24-04/template.json
make build-openclaw-24-04
```

Packer builds on **`s-2vcpu-4gb`**. Marketplace Droplets should use **at least 4 GB / 2 vCPU** (8 GB recommended). Gateway + Docker sandboxes + Control UI + TUI commonly freeze a 2 GB Droplet under memory pressure; first boot also enables a 2 GB swap file as a safety net.

## What Gets Installed

- **OpenClaw** `v2026.12.13` (pinned via `application_version` in `template.json`)
- **Node.js 24** ≥**24.22.1** — remediates CVE-2026-111497 (Brotli RCE; trackers VULN-5695 / VULN-5716 are labels for that CVE) — and **Docker** (sandbox image built at snapshot time and on first boot)
- **Caddy** – reverse proxy on ports 80/443 to `127.0.0.1:18789` with shortlived TLS by IP
- **UFW** – SSH (rate-limited), HTTP, HTTPS for host Caddy; Docker-published ports filtered via DOCKER-USER (`ufw route allow` or bind `127.0.0.1` to expose a container port)
- **fail2ban**
- Dedicated **`openclaw`** user and workspace under `/home/openclaw/.openclaw/`

## First Boot Behavior

1. Generates a unique `OPENCLAW_GATEWAY_TOKEN`
2. Installs Caddyfile (shortlived TLS for droplet IP) and starts `openclaw` + `caddy`
3. Syncs gateway tokens / `trustedProxies` into `openclaw.json`
4. If `MODEL_ACCESS_KEY` is set (droplet env or `/opt/openclaw.env`), configures Serverless Inference and skips the provider wizard
5. Otherwise hooks `/etc/setup_wizard.sh` into root `.bashrc` for first login
6. Removes SSH force-logout after init completes

## First Login / Access

1. Open `https://<droplet-ip>` and paste `OPENCLAW_GATEWAY_TOKEN` from the MOTD or `/opt/openclaw.env`
2. Complete Control UI pairing from SSH (`/opt/openclaw-control-ui-pairing.sh`)
3. If Serverless Inference was not auto-configured, the SSH wizard can set a provider

### Auto-configuration from droplet environment

| Variable | Required | Description |
|----------|----------|-------------|
| `MODEL_ACCESS_KEY` | Yes (for auto) | DigitalOcean model access key |
| `INFERENCE_MODEL` | No | Model id from the Serverless Inference API |

## Version Pinning

Edit `application_version` in `template.json` (OpenClaw npm version, e.g. `v2026.12.13`), then rebuild.

## On-droplet updates (shown in MOTD)

```bash
sudo /opt/update-openclaw.sh              # latest from npm only
```

The update script upgrades Node when below the CVE floor, refreshes `openclaw.service` PATH (`/usr/bin` first), stops the gateway, resolves npm `latest` to an **exact** `openclaw@<version>` pin (does not install via the floating `@latest` tag), runs `openclaw doctor --fix --yes --non-interactive` with `OPENCLAW_SERVICE_REPAIR_POLICY=external` (required because the 1-Click unit is root-owned/custom, not CLI-managed), syncs gateway config, ensures `openclaw-sandbox:trixie-slim` exists, and restarts only if doctor **and** the sandbox build succeed. If either fails mid-upgrade, the gateway is left stopped on the new package for manual repair.

When patching these helpers onto a live droplet (without a Marketplace rebuild), refresh **`/opt/build-openclaw-sandbox.sh` and `/opt/openclaw-sandbox/Dockerfile` together** — the build script refuses to tag `trixie-slim` from a bookworm Dockerfile.

### Live-droplet smoke (after deploying the script)

```bash
# 1) Manual doctor with external policy
# cd is required: sudo -u keeps /root as cwd, and OpenClaw's SQLite worker
# then fails with spawn /usr/bin/node EACCES (openclaw#204678).
sudo systemctl stop openclaw
cd /home/openclaw
sudo -u openclaw -H env HOME=/home/openclaw OPENCLAW_SERVICE_REPAIR_POLICY=external \
  openclaw doctor --fix --yes --non-interactive
sudo systemctl start openclaw

# 2) Update to latest
sudo /opt/update-openclaw.sh
```

Expect doctor to enter maintenance (no “ownership or shutdown could not be verified” / no spawn EACCES), then the gateway to restart.

## License

This builder configuration follows the same license as the droplet-1-clicks repository. OpenClaw licensing is governed by the upstream project.
