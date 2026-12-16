# TanStack Start

A DigitalOcean Marketplace 1-Click Droplet for [TanStack Start](https://tanstack.com/start) on **Ubuntu 24.04 LTS**. The image ships a sample TanStack Start app at `/var/www/app`, managed by **PM2** as the non-root `tanstack` user on port **3000**, with **Nginx** reverse-proxying HTTP on port **80**. Visiting the Droplet IP shows the starter app live.

## Software included

Pinned versions (also written to `/var/lib/digitalocean/application.info` at image build time for the Marketplace page):

| Component | Version / notes |
|-----------|-----------------|
| Ubuntu | 24.04 LTS |
| Node.js | **24.x** (NodeSource) |
| npm | Bundled with Node.js |
| TanStack Start | **1.170.1** (`@tanstack/react-start`) |
| TanStack CLI | **0.72.16** (image build scaffold) |
| Nginx | Reverse proxy (port 80 → `127.0.0.1:3000`) |
| PM2 | **7.1.4** |
| Certbot | `python3-certbot-nginx` for HTTPS |

## System requirements

The image is built on `s-1vcpu-2gb`, so the Marketplace minimum follows that size (snapshot disk is 50 GB). Serving the prebuilt sample is light; use more RAM/CPU when you run `npm run build` or host heavier apps.

| Use Case | RAM | CPU | Storage |
|----------|-----|-----|---------|
| Minimum | 2 GB | 1 vCPU | 50 GB |
| Recommended | 2 GB | 2 vCPU | 50 GB+ |
| Heavier builds / production | 4 GB+ | 2+ vCPU | 80 GB+ |

Networking: public IPv4; open ports 22, 80, and 443.

## Getting Started

1. Create a Droplet from the TanStack Start 1-Click (2 GB / 1 vCPU / 50 GB or larger).
2. Wait about one minute for first-boot setup to finish (password generation and service start).
3. Open `http://YOUR_DROPLET_IP` in a browser — the sample TanStack Start app should load.
4. SSH in as `root` and read `/root/.digitalocean_passwords` for the `tanstack` user password.
5. Review `/var/log/one_click_setup.log` if anything looks wrong on first boot.

### Replace the sample with your own app

```bash
# As root (or use sudo)
# Wipe sample including dotfiles/build output (.output, .git, etc.)
# (rm -rf /var/www/app/* leaves hidden files and can break git clone)
find /var/www/app -mindepth 1 -maxdepth 1 -exec rm -rf {} +

git clone https://github.com/you/your-tanstack-app.git /var/www/app

# Restore PM2 ecosystem (binds HOST/PORT/NITRO_HOST/NITRO_PORT to 127.0.0.1:3000)
cp /opt/tanstack-start-ecosystem.config.cjs /var/www/app/ecosystem.config.cjs
chown -R tanstack:tanstack /var/www/app

sudo -u tanstack -H bash -lc 'cd /var/www/app && npm install && npm run build'

# Nitro Node deploy: package.json should include
#   "start": "node .output/server/index.mjs"
# and the process must listen on 127.0.0.1:3000 (ecosystem env above).
sudo -u tanstack pm2 delete tanstack-start || true
sudo -u tanstack pm2 start /var/www/app/ecosystem.config.cjs
sudo -u tanstack pm2 save
```

If your app listens on a **different port**, edit Nginx:

```bash
sudo nano /etc/nginx/sites-available/default
# change proxy_pass http://127.0.0.1:3000; to your port
sudo nginx -t && sudo systemctl reload nginx
```

### Add a domain with HTTPS (Certbot)

1. Create an **A record** for your domain pointing at the Droplet public IP.
2. Wait for DNS to propagate.
3. Run:

```bash
sudo certbot --nginx -d example.com -d www.example.com
```

Certbot will obtain a Let's Encrypt certificate and update the Nginx site for HTTPS.

## Service management

| Action | Command |
|--------|---------|
| Start | `/opt/start-tanstack-start.sh` or `sudo -u tanstack pm2 start tanstack-start` |
| Stop | `/opt/stop-tanstack-start.sh` or `sudo -u tanstack pm2 stop tanstack-start` |
| Restart | `/opt/restart-tanstack-start.sh` or `sudo -u tanstack pm2 restart tanstack-start` |
| Status | `/opt/status-tanstack-start.sh` or `sudo -u tanstack pm2 status` |
| Rebuild + restart | `/opt/update-tanstack-start.sh` |
| Nginx reload | `sudo systemctl reload nginx` |

Always run PM2 commands as the `tanstack` user (or via the `/opt/*` helpers). Starting PM2 as root creates a second daemon and conflicts with the configured startup unit.

## Security notes

- UFW allows **SSH** (rate limited), **HTTP**, and **HTTPS** only.
- The app binds to **127.0.0.1:3000**; only Nginx is exposed on 80/443.
- The `tanstack` user password is generated on **first boot** and stored in `/root/.digitalocean_passwords` — nothing secret is baked into the snapshot.
- Setup output is logged to `/var/log/one_click_setup.log` (root-readable).

## Additional resources

- [TanStack Start docs](https://tanstack.com/start)
- [TanStack Start hosting / Nitro Node deploy](https://tanstack.com/start/latest/docs/framework/react/guide/hosting)
- [DigitalOcean Nginx + Certbot](https://docs.digitalocean.com/products/marketplace/catalog/)
