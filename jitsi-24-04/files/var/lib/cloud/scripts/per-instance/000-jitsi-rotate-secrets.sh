#!/bin/bash
# First-boot: rotate Packer-baked Jitsi TURN/XMPP secrets (MP-9244).
set -euo pipefail

MARKER=/var/lib/digitalocean/jitsi-secrets-rotated
ROTATE=/var/lib/digitalocean/jitsi-rotate-instance-secrets.sh
BUILD_HOSTNAME="${JITSI_BUILD_HOSTNAME:-jitsi.localhost}"

if [ -f "$MARKER" ]; then
  exit 0
fi

if [ ! -x "$ROTATE" ]; then
  echo "ERROR: missing rotate helper: ${ROTATE}" >&2
  exit 1
fi

# Prefer the Prosody host config that exists after image build / prior setup.
HOSTNAME="$BUILD_HOSTNAME"
if [ ! -f "/etc/prosody/conf.avail/${HOSTNAME}.cfg.lua" ]; then
  # Fall back to the first available Jitsi Prosody host config.
  for conf in /etc/prosody/conf.avail/*.cfg.lua; do
    [ -f "$conf" ] || continue
    base=$(basename "$conf" .cfg.lua)
    case "$base" in
      example.com|jaas|localhost) continue ;;
    esac
    HOSTNAME="$base"
    break
  done
fi

"$ROTATE" "$HOSTNAME"
install -d -m 0755 /var/lib/digitalocean
date -u +'%Y-%m-%dT%H:%M:%SZ' > "$MARKER"
chmod 0644 "$MARKER"
