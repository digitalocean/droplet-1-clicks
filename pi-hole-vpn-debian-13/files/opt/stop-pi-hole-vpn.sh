#!/bin/bash
set -euo pipefail
export PATH="/usr/local/sbin:/usr/local/bin:/usr/sbin:/usr/bin:/sbin:/bin"

timeout 30 systemctl stop pihole-FTL 2>/dev/null || true
timeout 30 systemctl stop wg-quick@wg0 2>/dev/null || true
timeout 30 systemctl stop unbound 2>/dev/null || true
echo "Pi-hole VPN services stopped."
