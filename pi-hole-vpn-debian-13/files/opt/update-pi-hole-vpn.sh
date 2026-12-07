#!/bin/bash
# Update OS packages + Pi-hole, then restart the VPN stack.
# After a successful pihole -up, sync application.info so Marketplace
# autoupdate / Vendor Portal see the current Core (and FTL/Web) versions.
set -euo pipefail
export DEBIAN_FRONTEND=noninteractive
export PATH="/usr/local/sbin:/usr/local/bin:/usr/sbin:/usr/bin:/sbin:/bin"

echo "Ensuring host DNS works for downloads..."
if [ -x /opt/pi-hole-vpn/00-ensure-host-dns.sh ]; then
  /opt/pi-hole-vpn/00-ensure-host-dns.sh || {
    echo "ERROR: host DNS is broken; fix /etc/resolv.conf then retry." >&2
    exit 1
  }
fi

if ! command -v pihole >/dev/null 2>&1; then
  echo "Pi-hole is not installed yet."
  echo "First-boot may still be running, or it failed earlier."
  echo
  echo "Check:"
  echo "  cat /var/lib/digitalocean/pi-hole-vpn-setup-status"
  echo "  tail -50 /var/log/pi-hole-vpn-onboot.log"
  echo
  echo "To repair incomplete setup (keeps existing WireGuard keys):"
  echo "  /opt/retry-pi-hole-vpn-setup.sh"
  exit 1
fi

# Avoid hanging forever on stuck apt/dpkg locks
if fuser /var/lib/dpkg/lock-frontend >/dev/null 2>&1 || \
   fuser /var/lib/apt/lists/lock >/dev/null 2>&1; then
  echo "ERROR: apt/dpkg is locked by another process. Wait or run:" >&2
  echo "  ps aux | grep -E 'apt|dpkg' | grep -v grep" >&2
  exit 1
fi

echo "Updating OS packages (apt; may take a few minutes)..."
timeout 180 apt-get -qqy -o Acquire::Retries=3 update
timeout 600 apt-get -qqy -o Dpkg::Options::="--force-confdef" \
             -o Dpkg::Options::="--force-confold" full-upgrade

echo "Updating Pi-hole (pihole -up)..."
if ! pihole -up; then
  echo "ERROR: pihole -up failed. Common causes: DNS, GitHub rate limits, or a partial install." >&2
  echo "Try: /opt/pi-hole-vpn/00-ensure-host-dns.sh && pihole -up" >&2
  exit 1
fi

echo "Restarting services..."
timeout 30 systemctl restart unbound || true
timeout 30 systemctl restart wg-quick@wg0 || true
timeout 30 systemctl restart pihole-FTL || true

if [ ! -x /opt/pi-hole-vpn/sync-application-info.sh ]; then
  echo "ERROR: missing /opt/pi-hole-vpn/sync-application-info.sh" >&2
  exit 1
fi
/opt/pi-hole-vpn/sync-application-info.sh

echo "Update complete."
/opt/status-pi-hole-vpn.sh || true
