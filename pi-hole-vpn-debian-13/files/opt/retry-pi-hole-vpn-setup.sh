#!/bin/bash
# Resume / repair a failed first-boot without regenerating WireGuard keys.
# Safe to re-run. Does NOT rewrite wg0.conf unless WireGuard was never set up.
set -euo pipefail

export DEBIAN_FRONTEND=noninteractive
export PATH="/usr/local/sbin:/usr/local/bin:/usr/sbin:/usr/bin:/sbin:/bin"

MARKER=/var/lib/digitalocean/pi-hole-vpn-initialized
PROGRESS=/var/lib/digitalocean/pi-hole-vpn-setup-status
LOG=/var/log/pi-hole-vpn-onboot.log
mkdir -p /var/lib/digitalocean /var/log

status() {
  printf '%s\n' "$1" | tee "${PROGRESS}"
}

exec > >(tee -a "${LOG}") 2>&1

echo "==== Pi-hole VPN setup retry $(date -u) ===="
status "retrying — repairing incomplete setup"

chmod +x /opt/pi-hole-vpn/*.sh \
         /opt/start-pi-hole-vpn.sh \
         /opt/stop-pi-hole-vpn.sh \
         /opt/restart-pi-hole-vpn.sh \
         /opt/status-pi-hole-vpn.sh \
         /opt/update-pi-hole-vpn.sh \
         /opt/regen-vpn-keys.sh \
         /etc/update-motd.d/99-one-click \
         /opt/retry-pi-hole-vpn-setup.sh 2>/dev/null || true

# Prefer --lock so NSS repair can run; unlocked ensure alone used to abort retry
# when dig@1.1.1.1 worked but getent failed (systemd-resolved NSS).
/opt/pi-hole-vpn/00-ensure-host-dns.sh --lock || /opt/pi-hole-vpn/00-ensure-host-dns.sh

if [ ! -f /etc/wireguard/wg0.conf ]; then
  status "configuring firewall + WireGuard (missing config)"
  /opt/pi-hole-vpn/01-firewall.sh
  /opt/pi-hole-vpn/02-wireguard.sh 1
  /opt/pi-hole-vpn/05-readme-wireguard.sh
else
  echo "WireGuard config present — leaving keys unchanged."
  /opt/pi-hole-vpn/ensure-wireguard.sh
fi

status "ensuring Unbound"
/opt/pi-hole-vpn/04-unbound.sh

# Re-run 03 when first-boot never finished (no marker) or any required piece is
# missing. Password can exist while gravity still failed — do not skip 03 just
# because FTL is up / password was set early.
if [ ! -f "${MARKER}" ] \
   || ! command -v pihole >/dev/null 2>&1 \
   || [ ! -x /usr/bin/pihole-FTL ] \
   || [ ! -f /root/.pihole_password ] \
   || [ ! -f /etc/pihole/gravity.db ] \
   || ! systemctl cat pihole-FTL >/dev/null 2>&1; then
  status "installing/repairing Pi-hole (this step can take several minutes)"
  /opt/pi-hole-vpn/03-pihole.sh
else
  echo "Pi-hole already installed — ensuring service is up."
  systemctl daemon-reload || true
  timeout 30 systemctl restart pihole-FTL || timeout 45 systemctl start pihole-FTL
fi

/opt/pi-hole-vpn/00-ensure-host-dns.sh || true

if [ -f /root/.pihole_password ] && [ -f /var/lib/digitalocean/wireguard-motd.txt ]; then
  pw="$(cat /root/.pihole_password)"
  if grep -q 'Pi-hole admin password:' /var/lib/digitalocean/wireguard-motd.txt; then
    sed -i "s|^Pi-hole admin password:.*|Pi-hole admin password: ${pw}|" \
      /var/lib/digitalocean/wireguard-motd.txt
  else
    {
      echo
      echo "Pi-hole admin password: ${pw}"
      echo "Reset with: pihole setpassword"
      echo "Admin UI (on VPN): http://pi.hole/admin"
    } >> /var/lib/digitalocean/wireguard-motd.txt
  fi
fi

status "verifying stack health"
/opt/pi-hole-vpn/assert-stack-healthy.sh

/opt/pi-hole-vpn/sync-application-info.sh

date -u > "${MARKER}"
status "complete"
echo "==== Pi-hole VPN setup retry complete $(date -u) ===="
/opt/status-pi-hole-vpn.sh || true
