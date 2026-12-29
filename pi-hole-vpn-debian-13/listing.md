# Pi-hole VPN 1-Click Application

Deploy a self-hosted VPN with network-wide ad blocking and recursive DNS. This
1-Click combines WireGuard, Pi-hole, and Unbound so you can block ads and trackers
on the go without relying on third-party DNS providers.

## What is Pi-hole VPN?

Pi-hole VPN gives you an on-demand VPN that you own and manage, with:

- **WireGuard** for modern, fast VPN connectivity
- **Pi-hole** for DNS-level ad and tracker blocking
- **Unbound** as a local recursive resolver (no need to forward all queries to
Google, Cloudflare, or OpenDNS)

Connect from the official WireGuard apps by scanning the QR codes shown on first
SSH login.

## System Requirements

| Resource | Minimum | Notes |
|----------|---------|-------|
| CPU | 1 vCPU | Sufficient for personal / small household use |
| RAM | 1 GB | Matches the Packer builder size |
| Disk | 10 GB | More if you retain long query logs |
| OS | Debian 13 | Bundled with this 1-Click |

## Included System Components

Verified on a rebuilt image (2026-12-08):

| Software | Version |
|----------|---------|
| Debian | 13 (trixie) |
| Pi-hole Core | 6.6 |
| Pi-hole Web | 6.6.1 |
| Pi-hole FTL | 6.9 |
| WireGuard tools | 1.0.20210914 |
| Unbound | 1.26.2 |
| iptables-persistent | 1.0.23 |
| qrencode | 4.1.1 |

- **WireGuard** — VPN server on UDP `51820` (alternate client ports `1194` / `123` redirected)
- **Pi-hole** — ad-blocking DNS; admin UI over the VPN at `http://pi.hole/admin` (pins also in
`/var/lib/digitalocean/application.info`)
- **Unbound** — recursive DNS on localhost port `5335`
- **iptables-persistent** — host firewall locked down to SSH + WireGuard
- **qrencode** — MOTD QR codes for WireGuard client import

## Getting Started

1. Create a Droplet from this 1-Click (1 GB recommended).
2. SSH in as soon as the Droplet is reachable: `ssh root@your_droplet_ip`

   (SSH is available during first-boot; setup continues in the background.)
3. First-boot finishes WireGuard keys, Unbound, and Pi-hole — typically

   **5–15 minutes** on a 1 GB Droplet. Watch progress with:
     `tail -f /var/log/pi-hole-vpn-onboot.log`
4. When the MOTD shows WireGuard QR codes, scan the **DNS Only** and/or

   **Full VPN** profiles with the [WireGuard app](https://www.wireguard.com/install/).
5. Connect to the VPN, then open `http://pi.hole/admin` and sign in with the

   password shown in the MOTD (also stored in `/root/.pihole_password`).

### Reserved / Floating IPs

1. Create the Droplet and assign the Reserved IP.
2. SSH in and scan the QR code.
3. Replace the Droplet IP with the Reserved IP in the WireGuard client config if needed.

### Multiple clients

```bash
/opt/regen-vpn-keys.sh 3
```

This regenerates **all** keys; existing clients must re-import configs.

## Start / Stop / Restart / Update

```bash
/opt/start-pi-hole-vpn.sh
/opt/stop-pi-hole-vpn.sh
/opt/restart-pi-hole-vpn.sh
/opt/status-pi-hole-vpn.sh
/opt/update-pi-hole-vpn.sh        # also refreshes /var/lib/digitalocean/application.info
/opt/retry-pi-hole-vpn-setup.sh   # repair incomplete first-boot (keeps VPN keys)
```

Version pins (Core / FTL / Web) live in `/var/lib/digitalocean/application.info`
for Marketplace listing and a future autoupdate hook:
`grep -E '^(application|ftl|web)_version=' /var/lib/digitalocean/application.info`

Or with systemd:

```bash
systemctl restart wg-quick@wg0
systemctl restart unbound
systemctl restart pihole-FTL
```

## Security notes

- The Pi-hole admin UI and DNS are **not** exposed on the public interface; only
SSH (22/tcp) and WireGuard (51820/udp, plus redirects) are reachable from the
internet.
- WireGuard private keys and the Pi-hole admin password are generated on first
boot and are unique per Droplet.

## Additional links

- Pi-hole documentation: https://docs.pi-hole.net/
- Pi-hole discourse / community: https://discourse.pi-hole.net/
- Pi-hole GitHub (Core): https://github.com/pi-hole/pi-hole
- WireGuard install (clients): https://www.wireguard.com/install/
- WireGuard documentation: https://www.wireguard.com/
- Unbound documentation: https://unbound.docs.nlnetlabs.nl/en/latest/
- Image source (droplet-1-clicks): https://github.com/digitalocean/droplet-1-clicks/tree/master/pi-hole-vpn-debian-13
- DigitalOcean support: https://www.digitalocean.com/support
- DigitalOcean community: https://www.digitalocean.com/community
