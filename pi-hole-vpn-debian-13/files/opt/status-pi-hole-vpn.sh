#!/bin/bash
set -euo pipefail
echo "=== WireGuard (wg-quick@wg0) ==="
systemctl --no-pager --full status wg-quick@wg0 || true
echo
echo "=== Unbound ==="
systemctl --no-pager --full status unbound || true
echo
echo "=== Pi-hole FTL ==="
systemctl --no-pager --full status pihole-FTL || true
echo
if command -v wg >/dev/null 2>&1; then
  echo "=== wg show ==="
  wg show || true
fi
