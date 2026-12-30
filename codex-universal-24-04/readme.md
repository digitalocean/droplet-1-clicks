# Codex Universal 1-Click Droplet Builder

This directory contains the Packer builder configuration for creating a Codex Universal 1-Click DigitalOcean Droplet image.

## Overview

[Codex Universal](https://github.com/openai/codex-universal) is OpenAI's reference Docker image for the multi-language development environment used in Codex. This builder pre-installs Docker, pulls the official latest image, and configures a persistent dev container with a mounted workspace at `/root/workspace`.

## Directory Structure

```
codex-universal-24-04/
├── template.json                    # Packer build configuration
├── readme.md                        # This file
├── listing.md                       # Marketplace catalog copy
├── scripts/
│   └── 010-codex-universal.sh      # Main installation script
└── files/
    ├── etc/
    │   ├── systemd/system/
    │   │   └── codex-universal.service
    │   └── update-motd.d/
    │       └── 99-one-click
    ├── opt/
    │   └── codex-universal/
    │       ├── codex-universal.env
    │       ├── docker-compose.yml
    │       ├── entrypoint-wrapper.sh
    │       ├── validate-codex-universal-env.sh
    │       ├── shell-codex-universal.sh
    │       ├── start-codex-universal.sh
    │       ├── stop-codex-universal.sh
    │       ├── restart-codex-universal.sh
    │       ├── update-codex-universal.sh
    │       ├── status-codex-universal.sh
    │       ├── codex-universal-version.sh
    │       └── test-codex-universal.sh
    └── var/
        └── lib/cloud/scripts/per-instance/
            └── 001_onboot
```

## Build Requirements

### Prerequisites

1. **Packer** — Install from https://www.packer.io/downloads
2. **DigitalOcean API Token** — Generate with write access from https://cloud.digitalocean.com/account/api/tokens

### Environment Setup

```bash
export DIGITALOCEAN_API_TOKEN="your_api_token_here"
```

### Build

From the repository root:

```bash
packer init config/plugins.pkr.hcl
packer build codex-universal-24-04/template.json
```

The build uses an `s-2vcpu-4gb` Droplet because the codex-universal image is large. Image pre-pull during build may take 10+ minutes.

## Configuration

| Variable | Default | Description |
|----------|---------|-------------|
| `application_name` | Codex Universal | Application tag name |
| `application_version` | latest | Human-readable tag label (`TAG` in env file) |

Default language runtimes are set in `files/opt/codex-universal/codex-universal.env`. Users can override via droplet environment variables on first boot (validated against upstream supported versions).

### Updating the Codex Universal image

```bash
/opt/codex-universal/update-codex-universal.sh
```

The update helper pulls the configured image tag from `/opt/codex-universal/.env` and restarts the service. To use a different tag, update `IMAGE` in that file, then rerun the helper.

## Runtime Behavior

1. **Packer build** — Installs Docker, pulls `ghcr.io/openai/codex-universal:latest`, enables systemd unit; `.env` is not left in the snapshot
2. **First boot** — `001_onboot` creates `.env` from template, validates droplet env overrides, starts `codex-universal.service`
3. **Usage** — User runs `/opt/codex-universal/shell-codex-universal.sh` to `docker exec` into the running container

## Security

- SSH-only UFW firewall; DOCKER-USER filters published container ports (MP-9247 / MP-9284)
- Local CVE-patched image (`codex-universal-do:cve-2026-12-21`) from pinned upstream digest (MP-9351)
- PHP 8.2.37 / 8.3.38 / 8.4.29 / 8.5.14; Node 22.24.0 / 24.24.0; Temurin Java; Erlang 27.3.4.21; Ruby 3.4.13 baked; container apt upgraded
- `CODEX_ENV_*` allowlist validation on boot (rejects EOL Node 18/20 and Java 22/23/24)
- `security_opt: no-new-privileges:true` on the container
- `/opt/codex-universal/test-codex-universal.sh` includes runtime security checks (UFW / DOCKER-USER + PHP/Node/Java/Erlang/apt floors)
- Docker API ports 2375/2376 are not opened

Extra `-p` / compose `ports:` publishes need `ufw route allow proto tcp from any to any port <container-port>`, or bind `127.0.0.1`. The default compose file publishes no host ports. The dev container runs as root by design.

### Rebuild QA (after Packer snapshot)

1. Packer build completes; Temurin / PHP / Node / Erlang / Ruby / apt gates in `010-codex-universal.sh` pass.
2. Getting Started + `/opt/codex-universal/test-codex-universal.sh` after first boot (UFW, SSH LIMIT/ALLOW, DOCKER-USER in `after.rules` / iptables, no default publishes, CVE floors).
3. Full droplet reboot; re-run the test script.
4. From another host: undeclared publish blocked — `docker run -d --name ufw-qa -p 6379:6379 redis:alpine` then `redis-cli -h <DROPLET_IP> ping` must fail; `ufw route allow proto tcp from any to any port 6379` then retest should succeed; remove container and rule when done.

## Notes

- No Caddy or HTTP ports — this is a terminal dev environment, not a web application
- The upstream image is amd64-only in production; DigitalOcean Droplets use amd64
- Related: `codex-cli-24-04/` installs the Codex CLI natively with DigitalOcean Serverless integration

## References

- https://github.com/openai/codex-universal
- https://platform.openai.com/docs/codex
