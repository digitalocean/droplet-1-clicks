#!/bin/bash
# Regenerate WireGuard server/client keys and refresh MOTD QR codes.
# Usage: /opt/regen-vpn-keys.sh [NUM_CLIENTS]
set -euo pipefail
exec /opt/pi-hole-vpn/02-wireguard.sh --regen "${1:-1}"
