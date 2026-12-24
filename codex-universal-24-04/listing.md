# Codex Universal 1-Click Application

Run [OpenAI codex-universal](https://github.com/openai/codex-universal) on DigitalOcean — the reference Docker image for the multi-language development environment used in [OpenAI Codex](https://platform.openai.com/docs/codex). Debug, customize, and develop in an environment that closely mirrors Codex cloud workspaces.

## What is Codex Universal?

`codex-universal` is OpenAI's base development container. It ships pre-built toolchains for modern software development so you can reproduce Codex-style environments on your own infrastructure.

- **Multi-language runtimes** — Python, Node.js, Rust, Go, Ruby, PHP, Java, Swift, and more
- **Version pinning** — Select language versions via `CODEX_ENV_*` environment variables
- **Persistent workspace** — `/root/workspace` on the host is mounted at `/workspace` in the container
- **Docker-based** — Official image from `ghcr.io/openai/codex-universal`
- **SSH workflow** — SSH into the droplet and open an interactive shell inside the container

## Key Features

- Approximate the OpenAI Codex cloud dev environment on a DigitalOcean Droplet
- Pre-configured default language versions (Python 3.12, Node 22, Rust 1.87, Go 1.23, and others)
- Override runtimes via `/opt/codex-universal/.env` or droplet environment variables at create time
- Helper scripts to start, stop, restart, update, and enter the environment
- Includes bun, Bazelisk, Erlang, and Elixir in the upstream image

## System Requirements

The codex-universal image is large and includes many language toolchains. Marketplace / Vendor Portal floors should match:

| Requirement | Value |
|-------------|-------|
| `minMemory` | **8 GB** |
| `minDiskRequirement` | **160 GB** |

Droplet size guide:

| Use Case | RAM | CPU | Storage |
|----------|-----|-----|---------|
| Minimum (Marketplace floor) | 8 GB | 4 vCPU | 160 GB |
| Recommended | 8 GB+ | 4 vCPU+ | 160 GB+ |

## Included System Components

- **Ubuntu 24.04 LTS** — Base operating system
- **Docker & Docker Compose** — Container runtime
- **Codex Universal** — local CVE-patched image `codex-universal-do:cve-2026-12-21` (from pinned `ghcr.io/openai/codex-universal` digest)
- **systemd service** — `codex-universal.service` keeps the dev container running
- **UFW Firewall** — SSH only (rate-limited); Docker publishes filtered via DOCKER-USER

## Getting Started

### 1. Deploy the Droplet

1. Select this 1-Click App from the DigitalOcean Marketplace
2. Choose at least **8 GB RAM** and **160 GB** disk (Marketplace minimum)
3. Add your SSH key for secure access
4. Optionally set `CODEX_ENV_*` droplet environment variables to customize language versions
5. Create the Droplet

### 2. Wait for First Boot

First boot starts the Codex Universal container and runs language runtime setup. This can take several minutes.

### 3. SSH In

```bash
ssh root@your-droplet-ip
```

### 4. Enter the Development Environment

```bash
/opt/codex-universal/shell-codex-universal.sh
```

Inside the container, your workspace is at `/workspace`. On the host, the same files live in `/root/workspace`.

### 5. Work on Your Project

```bash
# On the host (before or after entering the shell)
cd /root/workspace
git clone https://github.com/your-org/your-repo.git

# Enter the Codex environment
/opt/codex-universal/shell-codex-universal.sh

# Inside the container
cd /workspace/your-repo
python3 --version
node --version
rustc --version
```

## Configuring Language Runtimes

Edit `/opt/codex-universal/.env` and set `CODEX_ENV_*` variables, then restart:

```bash
/opt/codex-universal/restart-codex-universal.sh
```

Supported variables (see [upstream docs](https://github.com/openai/codex-universal#configuring-language-runtimes)):

| Variable | Example |
|----------|---------|
| `CODEX_ENV_PYTHON_VERSION` | `3.12` |
| `CODEX_ENV_NODE_VERSION` | `22` |
| `CODEX_ENV_RUST_VERSION` | `1.87.0` |
| `CODEX_ENV_GO_VERSION` | `1.23.8` |
| `CODEX_ENV_SWIFT_VERSION` | `6.2` |
| `CODEX_ENV_RUBY_VERSION` | `3.4.13` |
| `CODEX_ENV_PHP_VERSION` | `8.4` |
| `CODEX_ENV_JAVA_VERSION` | `21` |

**PHP note:** This 1-Click rebuilds PHP **8.2.37**, **8.3.38**, **8.4.29**, and **8.5.14** via phpenv/php-build ([2026-12-17 security releases](https://www.php.net/news/2026-12-17-1/php-8-2-37-php-8-3-38-php-8-4-29-php-8-5-14-and-php-8-6-1-released)), including Critical fixes such as [CVE-2026-128988](https://www.cve.org/CVERecord?id=CVE-2026-128988). Default `CODEX_ENV_PHP_VERSION` is **8.4**; all four majors are available as `{major}snapshot` builds.

**Node.js note:** This 1-Click ships only Node **22** (`22.24.0`+) and **24** (`24.24.0`+), patched for the [Dec 9 2026 High batch](https://nodejs.org/en/blog/vulnerability/december-2026-security-releases) and [CVE-2026-111497](https://nodejs.org/en/blog/vulnerability/october-2026-security-releases). Upstream also documents Node 18/20; those majors are end-of-life with no fix and are **not** installed here. Set `CODEX_ENV_NODE_VERSION` to `22` or `24` only (droplet create-time `=18`/`=20` will fail validation).

**Java note:** This 1-Click ships Eclipse Temurin only (**25.0.5.1**, **21.0.13.1** default, **17.0.21.1**, **11.0.33.1**) for [CVE-2026-114938](https://nvd.nist.gov/vuln/detail/CVE-2026-114938) (Java4Shell). Upstream OpenJDK and EOL majors **22** / **23** / **24** are **not** installed. Set `CODEX_ENV_JAVA_VERSION` to `25`, `21`, `17`, or `11` only.

**Erlang note:** Erlang/OTP is bumped to **27.3.4.21** (2026-12-09 OTP security patch). Ruby **3.4.13** is baked into the image for [CVE-2026-132825](https://www.cve.org/CVERecord?id=CVE-2026-132825).

You can also pass these as droplet environment variables when creating the Droplet.

## Reason for update (Vendor Portal)

Remediate MP-9351: restore Temurin Java4Shell (`CVE-2026-114938`); bump PHP to 2026-12-17 Critical floors; Node Dec 9 High; Erlang/OTP 27.3.4.21; bake Ruby 3.4.13; upgrade container apt (`libbrotli1` / zlib / apt).

## Managing the Service

| Action | Command |
|--------|---------|
| Enter shell | `/opt/codex-universal/shell-codex-universal.sh` |
| Start | `/opt/codex-universal/start-codex-universal.sh` |
| Stop | `/opt/codex-universal/stop-codex-universal.sh` |
| Restart | `/opt/codex-universal/restart-codex-universal.sh` |
| Update image | `/opt/codex-universal/update-codex-universal.sh` |
| Status | `/opt/codex-universal/status-codex-universal.sh` |
| Version info | `/opt/codex-universal/codex-universal-version.sh` |

Or use systemd directly:

```bash
systemctl status codex-universal
systemctl restart codex-universal
journalctl -u codex-universal -f
```

## Updating

Pull the latest configured image and restart:

```bash
/opt/codex-universal/update-codex-universal.sh
```

The image defaults to `ghcr.io/openai/codex-universal:latest`. To use a different tag, edit `IMAGE` in `/opt/codex-universal/.env`, then rerun the update helper.

## Security Notes

- Only SSH (port 22) is exposed by default; UFW rate-limits SSH connections
- No web interface or HTTP ports are opened
- Docker image is pulled from the upstream latest tag at build time and first boot
- `CODEX_ENV_*` droplet environment variables are validated against upstream supported versions on first boot
- Store secrets and API keys outside the image; configure them at runtime
- The dev container runs as root — suitable for development, not for production
- Docker-published ports (`-p` / compose `ports:`) are filtered via DOCKER-USER. Extra public publishes need `ufw route allow proto tcp from any to any port <container-port>` (or bind `127.0.0.1:...`). Docker API ports 2375/2376 are not opened.
- Run `/opt/codex-universal/test-codex-universal.sh` to verify runtime and security checks

## Resources

- [codex-universal on GitHub](https://github.com/openai/codex-universal)
- [OpenAI Codex documentation](https://platform.openai.com/docs/codex)
- [DigitalOcean Droplet documentation](https://docs.digitalocean.com/products/droplets/)

## License

Codex Universal is maintained by OpenAI. See the [upstream repository](https://github.com/openai/codex-universal) for license terms.
