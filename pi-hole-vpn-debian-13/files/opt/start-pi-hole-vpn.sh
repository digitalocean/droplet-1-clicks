#!/bin/bash
set -euo pipefail
export PATH="/usr/local/sbin:/usr/local/bin:/usr/sbin:/usr/bin:/sbin:/bin"

# WireGuard first — Pi-hole FTL binds only to wg0.
/opt/pi-hole-vpn/ensure-wireguard.sh
timeout 30 systemctl start unbound

# Never soft-start a missing unit ("Unit pihole-FTL.service could not be found").
if ! systemctl cat pihole-FTL >/dev/null 2>&1; then
  if [ -f /etc/systemd/system/pihole-FTL.service ]; then
    systemctl daemon-reload || true
  fi
fi
if ! systemctl cat pihole-FTL >/dev/null 2>&1; then
  echo "ERROR: pihole-FTL.service could not be found — run /opt/retry-pi-hole-vpn-setup.sh" >&2
  exit 1
fi
timeout 45 systemctl start pihole-FTL
echo "Pi-hole VPN services started."
/opt/status-pi-hole-vpn.sh
