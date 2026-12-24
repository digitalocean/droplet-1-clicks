#!/bin/bash
# Gracefully stop OpenShell sandboxes before host shutdown/reboot.
#
# OpenShell 0.0.116 latches Phase: Error when a Ready sandbox's container is
# SIGTERM'd by host reboot. A clean `openshell sandbox stop` leaves Stopped,
# which survives reboot and can be started again (or by nemoclaw-reboot-recover).
set -euo pipefail

export HOME="${HOME:-/root}"
export XDG_RUNTIME_DIR="${XDG_RUNTIME_DIR:-/run/user/$(id -u)}"
export PATH="/usr/local/bin:/usr/bin:/bin:${PATH}"

LOG_TAG="nemoclaw-sandbox-clean-stop"
log() { echo "${LOG_TAG}: $*"; }

if [ -s "${HOME}/.nvm/nvm.sh" ]; then
  # shellcheck disable=SC1091
  . "${HOME}/.nvm/nvm.sh" || true
fi

if ! command -v openshell >/dev/null 2>&1; then
  log "openshell not installed; nothing to stop"
  exit 0
fi

names="$(
  openshell sandbox list 2>/dev/null | awk '
    NR == 1 { next }
    {
      phase = $NF
      name = $1
      if (name == "" || name == "NAME") next
      if (phase == "Ready" || phase == "Starting" || phase == "Stopping") print name
    }
  ' || true
)"

if [ -z "${names}" ]; then
  log "no running sandboxes"
  exit 0
fi

while IFS= read -r name; do
  [ -n "${name}" ] || continue
  log "openshell sandbox stop ${name}"
  openshell sandbox stop "${name}" >/dev/null 2>&1 \
    || log "WARN: stop ${name} failed (continuing)"
done <<< "${names}"

log "done"
exit 0
