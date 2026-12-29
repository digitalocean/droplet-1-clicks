#!/bin/bash
# Rotate Packer-baked Jitsi TURN/XMPP secrets once per cloud instance (MP-9244).
# Cloud-init runs this on first boot. jitsi-rotate-instance-secrets.service retries
# a failed run on later boots. A snapshot clone has a new instance-id, so it rotates again.
set -euo pipefail

MARKER=/var/lib/digitalocean/jitsi-secrets-rotated
LOCK=/var/lib/digitalocean/jitsi-secrets-rotate.lock
ROTATE=/var/lib/digitalocean/jitsi-rotate-instance-secrets.sh
INSTANCE_ID_FILE=/var/lib/cloud/data/instance-id
BUILD_HOSTNAME="${JITSI_BUILD_HOSTNAME:-jitsi.localhost}"

install -d -m 0755 /var/lib/digitalocean
exec 9>"$LOCK"
flock 9

if [ ! -s "$INSTANCE_ID_FILE" ]; then
  echo "ERROR: cloud instance-id is missing; rotation will retry" >&2
  exit 1
fi
current_id=$(tr -d '[:space:]' < "$INSTANCE_ID_FILE")

if [ -f "$MARKER" ] && [ "$(tr -d '[:space:]' < "$MARKER")" = "$current_id" ]; then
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

# Record success only after rotation returns. A snapshot keeps this file, but a
# new Droplet has a different instance-id and rotates again.
printf '%s\n' "$current_id" > "$MARKER"
chmod 0644 "$MARKER"
