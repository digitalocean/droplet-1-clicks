# Goose 1-Click Application

Deploy [Goose](https://github.com/aaif-goose/goose), an open source, extensible AI agent for the terminal and beyond. This image installs **nginx**, **ttyd**, and the **Goose CLI** during the build, ships a **DigitalOcean Inference** declarative provider for Goose, and on first **SSH** login as **root** you can set a **web console password** (nginx + HTTP Basic Auth + **Let's Encrypt** for the Droplet's **public IPv4**) or leave the password **empty** to **skip nginx** entirely and use **CLI-only** until you run **`/opt/goose/enable-web-console.sh`** later.

## What is Goose?

Goose is an AI agent framework for real work: install packages, run commands, edit files, and iterate with the LLM providers you configure. It supports many providers and extensions (including MCP) and is distributed as a CLI you can install from upstream releases.

## What this 1-Click configures

| Component | Role |
|-----------|------|
| **ttyd** | Web terminal on a local Unix socket (`/run/ttyd-goose/ttyd.sock`), started only when the web console is enabled. Requires its own credentials (same user/password as nginx Basic Auth). |
| **nginx** | Listens on 80/443, terminates TLS, enforces **HTTP Basic Auth**, rejects cross-origin WebSocket upgrades, reverse-proxies to ttyd. |
| **Certbot (venv)** | `/opt/certbot-venv` with Certbot 5.4+ for **IP address** certificates using Let's Encrypt's **shortlived** profile (six-day lifetime; renewal is scheduled). |
| **First-login script** | `/opt/goose/first-login-setup.sh` (hooked from `/root/.bashrc` until setup completes). |
| **Goose CLI** | Installed at **image build** time (`goose-24-04/scripts/goose.sh`) to `/usr/local/bin/goose` so a broken upstream install fails Packer instead of first login. |
| **Enable web later** | `/opt/goose/enable-web-console.sh` — prompts for password, starts ttyd-goose + nginx, TLS, Certbot, renewal cron. |
| **DigitalOcean Inference** | Declarative provider id **`digitalocean_inference`** (`digitalocean_inference.json` → `~/.config/goose/custom_providers/`). Default model **`minimax-m2.5`**. Optional key during first login or via `/opt/goose/configure-do-key.sh`. Writes `secrets.yaml`, sets `GOOSE_PROVIDER` / `GOOSE_MODEL`, enables file-backed secrets (`GOOSE_DISABLE_KEYRING`), and loads `DO_MODEL_ACCESS_API_KEY` from `/etc/profile.d` plus `.bashrc` (non-login SSH). |

## System requirements

| Use case | RAM | CPU |
|----------|-----|-----|
| CLI + web console, cloud models | 1 GB | 1 vCPU |
| Heavier local tooling / large repos | 2–4 GB+ | 2 vCPU+ |

## Getting started

### 1. Create the Droplet

Choose this 1-Click in the DigitalOcean Marketplace and wait for provisioning.

### 2. SSH as root (required once)

```bash
ssh root@YOUR_DROPLET_IPV4
```

The first interactive login runs the setup wizard. It will:

1. **Prompt for a web console password.** Enter the same password twice, **minimum 8 characters**, to enable nginx, HTTP Basic Auth, and the browser terminal. **Leave both prompts empty** (press Enter twice each time) if you **do not** want nginx or a public HTTPS web UI; you can enable the web console later with **`/opt/goose/enable-web-console.sh`**.
2. **If you set a web password:** a **local copy** is saved at `/root/.goose_web_console_password.txt` (mode `600`), **ttyd-goose** and nginx serve the web terminal, and **Certbot** requests a **Let's Encrypt** certificate for this Droplet's **public IPv4** (short-lived IP profile) with renewal configured. **If you skipped the password**, ttyd, nginx, and Certbot for the browser stay off until you run **`/opt/goose/enable-web-console.sh`**.
3. The **Goose CLI** is already on the image from the build; use `goose --version` to confirm. Run `goose configure` when you want other providers beyond what the wizard sets up for DigitalOcean Inference.

4. **Optional — DigitalOcean Inference:** enter your [model access key](https://cloud.digitalocean.com/model-studio/manage-keys) when prompted (**Inference > Manage > Create Model Access Key**), or press Enter to skip and run `/opt/goose/configure-do-key.sh` later. The image installs **DigitalOcean Inference** (`GOOSE_PROVIDER: digitalocean_model`) against `https://inference.do-ai.run/v1` with the same model ids as the OpenClaw/OpenCode 1-Clicks (for example `minimax-m2.5`, `kimi-k3`, `anthropic-claude-4.5-sonnet`). Default model is **`minimax-m2.5`**; edit `GOOSE_MODEL` in `~/.config/goose/config.yaml` or use `goose configure` to switch. If you enter a key, you do **not** need to run `goose configure` for DigitalOcean Inference alone.

### 3. Open the web console (if enabled)

If you set a web password at first login, or you already ran **`/opt/goose/enable-web-console.sh`**, open in a browser:

```text
https://YOUR_DROPLET_IPV4/
```

- **Username:** `goose`  
- **Password:** the value you chose  

Your browser may briefly show a warning if the temporary **self-signed** certificate is still in use (for example, if Let's Encrypt issuance failed). After a successful issuance, the certificate chain is publicly trusted (short-lived IP profile).

### 3b. Enable the web console later

If you skipped the web password on first login, run as **root** over SSH:

```bash
/opt/goose/enable-web-console.sh
```

You will be prompted for a password (8+ characters). The script starts ttyd-goose, configures nginx, requests a Let's Encrypt IP certificate when possible, and installs the renewal cron job.

### 4. Use Goose on the CLI

```bash
goose configure    # optional: other providers or to change defaults away from DO Inference
goose --help
```

If you saved a DigitalOcean Inference key at first login (or via `/opt/goose/configure-do-key.sh`), Goose uses **DigitalOcean Inference** with default model **minimax-m2.5**; run `goose configure` only if you want a different provider or model.

## TLS, Let's Encrypt, and IP addresses

Let's Encrypt issues **IP address** certificates only under the **shortlived** profile (about **six days**). This image:

- Installs Certbot in `/opt/certbot-venv` (newer than the Ubuntu `apt` Certbot, so `--ip-address` and `--preferred-profile shortlived` work with **webroot** while nginx keeps serving port 80).
- Adds `/etc/cron.d/goose-certbot-renew` to run `certbot renew` twice daily with a **deploy hook** that reloads nginx (only after the web console has been enabled with a password).

If issuance fails (firewall, rate limits, or connectivity), nginx continues using `/etc/ssl/goose/selfsigned.crt` until you fix the issue and re-run Certbot manually (see `/opt/goose/README.txt`).

## Firewall and ports

UFW is configured via `014-ufw-nginx.sh`: **SSH**, **HTTP**, and **HTTPS** are allowed. ttyd listens only on a local Unix socket (not a TCP port) and only while the web console is enabled; only nginx is public. If you never use the web console, you may tighten UFW if you prefer.

## Files and paths

| Path | Purpose |
|------|---------|
| `/opt/goose/README.txt` | Operator quick reference |
| `/opt/goose/first-login-setup.sh` | First-login wizard |
| `/opt/goose/configure-do-key.sh` | Set or remove `DO_MODEL_ACCESS_API_KEY` for DO Inference |
| `/opt/goose/migrate-do-provider-id.sh` | Refresh declarative JSON and rewrite legacy `GOOSE_PROVIDER: kimi` → `digitalocean_model` |
| `/opt/goose/lib-goose-do.sh` | Shared helpers (sourced by setup scripts; not run directly) |
| `/root/.config/goose/secrets.yaml` | DO Inference key for Goose (when configured) |
| `/root/.config/goose/config.yaml` | `GOOSE_PROVIDER`, `GOOSE_MODEL`, `GOOSE_DISABLE_KEYRING` when DO Inference is configured |
| `/opt/goose/custom_providers/digitalocean_model.json` | Declarative provider definition (copied to `/root/.config/goose/custom_providers/`) |
| `/etc/profile.d/goose-do.sh` | Optional `export DO_MODEL_ACCESS_API_KEY=…` (mode 600); also sourced from `.bashrc` |
| `/opt/goose/enable-web-console.sh` | Prompt for password; start ttyd-goose, nginx, TLS, Certbot, cron |
| `/root/.goose-web-console-disabled` | Present if you skipped the web password at first login |
| `/opt/goose/nginx-*.conf.tpl` | nginx templates used during boot / setup |
| `/etc/nginx/.goose-ttyd.htpasswd` | HTTP Basic credentials for the web console |
| `/etc/goose/ttyd.env` | ttyd `-c` credentials (`TTYD_CRED`); mode `600`; created when the console is enabled |
| `/etc/systemd/system/ttyd-goose.service` | Goose ttyd unit (Unix socket; package `ttyd` unit is masked) |
| `/root/.goose_web_console_password.txt` | Plain-text copy of the web password (remove when appropriate) |
| `/root/.goose-first-login-done` | Marker that first-login completed |
| `/opt/certbot-venv/bin/certbot` | Certbot for issuance and renewal |

## Documentation and support

- **Upstream project:** https://github.com/aaif-goose/goose  
- **DigitalOcean Community:** https://www.digitalocean.com/community  

This Marketplace image is maintained for convenience; for product bugs and features, use the upstream Goose project.
