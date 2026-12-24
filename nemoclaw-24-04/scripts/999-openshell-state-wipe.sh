#!/bin/bash
set -euo pipefail

## Final OpenShell gateway wipe after common/scripts/900-cleanup.sh.
## Install/start during the Packer build leaves shared KEK, TLS, JWT, and DB
## under /root/.local/state/openshell (and client mtls under .config). generate-certs
## does not overwrite existing files, so every droplet from the snapshot would
## share identical crypto (MP-9353).
##
## Also clear the NemoClaw docker-driver gateway path if present
## (~/.local/state/nemoclaw/openshell-docker-gateway) so alternate layouts
## cannot retain packer-baked crypto either.
##
## Stop the gateway only — do not disable the unit, so first boot / onboard can
## still start it and mint fresh per-droplet keys.
##
## Also drop the npm cache (~118 MB) called out in the same QA ticket.

export XDG_RUNTIME_DIR="${XDG_RUNTIME_DIR:-/run/user/$(id -u)}"

if command -v systemctl >/dev/null 2>&1; then
  systemctl --user stop nemoclaw-openshell-gateway.service 2>/dev/null || true
  systemctl --user stop openshell-gateway.service 2>/dev/null || true
  systemctl stop openshell-gateway.service 2>/dev/null || true
fi
pkill -x openshell-gateway 2>/dev/null || true

rm -rf \
  /root/.local/state/openshell \
  /root/.local/state/nemoclaw/openshell-docker-gateway \
  /root/.config/openshell
rm -rf /root/.npm
