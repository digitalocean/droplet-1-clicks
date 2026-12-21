# Pi-hole VPN (Debian 13)

Packer build for the DigitalOcean Marketplace **Pi-hole VPN** 1-Click.

Migrated from [digitalocean/marketplace-pi-hole-vpn](https://github.com/digitalocean/marketplace-pi-hole-vpn)
(HCL / Debian 11) into this repo as JSON Packer on **Debian 13**, following the
droplet-1-clicks layout.

Stack (configured on first boot so keys/passwords are unique per Droplet):

- **WireGuard** — VPN (UDP 51820, with redirects from 1194/123)
- **Pi-hole** — ad-blocking DNS (admin UI only reachable over the VPN)
- **Unbound** — recursive DNS on `127.0.0.1:5335` for Pi-hole

## Build

Provisioner paths are relative to the **repository root**.

```sh
export DIGITALOCEAN_API_TOKEN=your_do_token

make validate-pi-hole-vpn-debian-13
make build-pi-hole-vpn-debian-13
```

Or:

```sh
packer validate pi-hole-vpn-debian-13/template.json
packer build pi-hole-vpn-debian-13/template.json
```

Build runs `scripts/99-pi-hole-vpn-regression.sh` after image prep (layout, seed,
drop-in, baked Pi-hole cache, hang mitigations).

`template.json` pins (all three kept for reproducible bake; same idea as
Ghost `ghost_cli_version` / OpenSearch `dashboards_version`):

| Variable | Current | Component | Also in `application.info`? |
|----------|---------|-----------|------------------------------|
| `application_version` | `6.6` | Pi-hole Core | **Yes** — Marketplace / future autoupdate pin |
| `web_version` | `6.6.1` | Web UI | Yes (`web_version=`) |
| `ftl_version` | `6.9` | FTL binary | Yes (`ftl_version=`) |

Custom `scripts/020-application-tag.sh` writes those keys (Matrix-style). After
first boot and `/opt/update-pi-hole-vpn.sh`, `sync-application-info.sh` refreshes
them from live `pihole -v`. A dedicated Vendor autoupdate script is **not** wired
yet; when added, it should read/update `application_version` in
`/var/lib/digitalocean/application.info`.

Packer clones Core + Web into `/var/lib/digitalocean/pihole-cache/` and downloads
the pinned **FTL amd64** binary there (not `/releases/latest`), so first boot does
not need `api.github.com` or `release-assets.githubusercontent.com` for FTL.
**x86_64 only** — Marketplace Droplets; arm64 is not supported.

## First boot

`001_onboot` unlocks SSH **immediately**, then runs firewall → WireGuard → host
DNS hardening → Unbound → unattended Pi-hole install. Progress:

```sh
tail -f /var/log/pi-hole-vpn-onboot.log
cat /var/lib/digitalocean/pi-hole-vpn-setup-status
```

Expect **about 5–15 minutes** on a 1 GB Droplet (Pi-hole gravity + FTL). Host
DNS is forced to DigitalOcean/public resolvers so Unbound on `:5335` cannot
break package/GitHub downloads. WireGuard client `Endpoint` prefers public
IPv4. Pi-hole git remotes are reset to GitHub after the baked cache install so
`/opt/update-pi-hole-vpn.sh` works.

If first-boot fails, MOTD shows `FAILED` and:

```sh
/opt/retry-pi-hole-vpn-setup.sh
```

## Validate on a test Droplet (required before merge)

Rebuild with this tree, then:

1. Create a Droplet from the **new** snapshot (1 GB RAM is enough).
2. SSH as soon as the Droplet is up (setup continues in the background).
3. Wait until status is `complete`:
   `cat /var/lib/digitalocean/pi-hole-vpn-setup-status`
4. Run the baked smoke test (must exit 0):
   `/opt/live-smoke-pi-hole-vpn.sh`
5. Scan WireGuard QR codes from the MOTD; connect and open `http://pi.hole/admin`.
6. `systemctl status wg-quick@wg0 unbound pihole-FTL`
7. Confirm `/root/.pihole_password` matches the MOTD password.
8. `git -C /etc/.pihole remote -v` should show GitHub (not the local cache).
9. Reboot and confirm services come back; re-run `/opt/live-smoke-pi-hole-vpn.sh`.
