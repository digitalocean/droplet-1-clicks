#!/bin/bash
# Exit 0 only when WireGuard, Unbound, and Pi-hole FTL look healthy.
# Used before writing the first-boot "complete" marker.
set -euo pipefail

export PATH="/usr/local/sbin:/usr/local/bin:/usr/sbin:/usr/bin:/sbin:/bin"

wait_active() {
  local unit="$1"
  local seconds="${2:-30}"
  local i
  for i in $(seq 1 "${seconds}"); do
    if systemctl is-active --quiet "${unit}"; then
      return 0
    fi
    sleep 1
  done
  echo "ERROR: ${unit} is not active (state: $(systemctl is-active "${unit}" 2>/dev/null || echo unknown))" >&2
  systemctl --no-pager --full status "${unit}" >&2 || true
  return 1
}

if [ ! -f /etc/wireguard/wg0.conf ]; then
  echo "ERROR: missing /etc/wireguard/wg0.conf" >&2
  exit 1
fi

if ! command -v pihole >/dev/null 2>&1; then
  echo "ERROR: pihole CLI not installed" >&2
  exit 1
fi

if ! systemctl cat pihole-FTL >/dev/null 2>&1; then
  echo "ERROR: pihole-FTL unit missing" >&2
  exit 1
fi

# Bring WG up if it drifted to inactive; also verifies boot enable/symlink.
/opt/pi-hole-vpn/ensure-wireguard.sh
timeout 30 systemctl start unbound || true
timeout 45 systemctl start pihole-FTL 2>/dev/null || true

wait_active "wg-quick@wg0" 20
wait_active "unbound" 20
wait_active "pihole-FTL" 45

# Reboot persistence: enabled or wants/ link must exist (Requires=FTL alone is not enough).
if ! systemctl is-enabled --quiet wg-quick@wg0.service 2>/dev/null \
   && [ ! -e /etc/systemd/system/multi-user.target.wants/wg-quick@wg0.service ]; then
  echo "ERROR: wg-quick@wg0 is not enabled for boot (FTL Requires= would fail after reboot)" >&2
  exit 1
fi

# Unbound must answer on the Pi-hole upstream port
if ! timeout 8 dig +time=3 +tries=2 @127.0.0.1 -p 5335 example.com A >/dev/null 2>&1; then
  echo "ERROR: Unbound not answering on 127.0.0.1#5335" >&2
  exit 1
fi

echo "Stack healthy: wg-quick@wg0, unbound, pihole-FTL."
