#!/bin/bash
# Recover OpenShell sandboxes after host reboot (NemoClaw / OpenShell 0.0.116).
#
# OpenShell creates sandbox containers with restart-policy "no". After reboot the
# container is Exited and the gateway latches Phase: Error, which refuses
# start/stop/launch (NVIDIA/NemoClaw#15339). Workaround:
#   1) ensure gateway is up
#   2) start exited openshell-managed containers
#   3) if still Error: stop gateway → Error→Stopped DB patch → start gateway
#   4) openshell sandbox start for Stopped sandboxes
#
# Safe no-op before first onboard (no state / no containers).
set -euo pipefail

export HOME="${HOME:-/root}"
export XDG_RUNTIME_DIR="${XDG_RUNTIME_DIR:-/run/user/$(id -u)}"
export PATH="/usr/local/bin:/usr/bin:/bin:${PATH}"

LOG_TAG="nemoclaw-reboot-recover"
log() { echo "${LOG_TAG}: $*"; }

# nvm node/openshell shims for non-interactive root.
if [ -s "${HOME}/.nvm/nvm.sh" ]; then
  # shellcheck disable=SC1091
  . "${HOME}/.nvm/nvm.sh" || true
fi
# shellcheck disable=SC1091
[ -f /etc/profile.d/nemoclaw-sandbox-node.sh ] && . /etc/profile.d/nemoclaw-sandbox-node.sh || true

wait_for_docker() {
  local i
  for i in $(seq 1 60); do
    if command -v docker >/dev/null 2>&1 && docker info >/dev/null 2>&1; then
      return 0
    fi
    sleep 2
  done
  log "WARN: docker not ready; skipping sandbox recovery"
  return 1
}

gateway_stop() {
  if command -v systemctl >/dev/null 2>&1; then
    systemctl --user stop nemoclaw-openshell-gateway.service 2>/dev/null || true
    systemctl --user stop openshell-gateway.service 2>/dev/null || true
    systemctl stop openshell-gateway.service 2>/dev/null || true
  fi
  pkill -x openshell-gateway 2>/dev/null || true
  # Brief settle so SQLite locks drop.
  sleep 2
}

gateway_start() {
  if command -v systemctl >/dev/null 2>&1; then
    # Prefer the NemoClaw-managed user unit when present.
    if systemctl --user start nemoclaw-openshell-gateway.service 2>/dev/null; then
      return 0
    fi
    if systemctl --user start openshell-gateway.service 2>/dev/null; then
      return 0
    fi
    if systemctl start openshell-gateway.service 2>/dev/null; then
      return 0
    fi
  fi
  if command -v openshell >/dev/null 2>&1; then
    # Best-effort: some installs expose `openshell gateway start`.
    openshell gateway start >/dev/null 2>&1 || true
  fi
}

start_exited_openshell_containers() {
  local ids id name line
  if ! command -v docker >/dev/null 2>&1; then
    return 0
  fi
  # Labels used by OpenShell / NemoClaw Docker-driver sandboxes.
  ids="$(docker ps -aq \
    --filter 'label=openshell.ai/managed-by=openshell' \
    --filter 'status=exited' 2>/dev/null || true)"
  if [ -z "${ids}" ]; then
    # Fallback: docker-driver sandboxes are named openshell-<ns>--<sandbox>-<suffix>.
    # Do not start every exited container with an openshell- prefix (gateways, helpers).
    ids=""
    while IFS= read -r line; do
      [ -n "${line}" ] || continue
      id="${line%% *}"
      name="${line#* }"
      case "${name}" in
        openshell-*--*)
          ids="${ids:+${ids} }${id}"
          ;;
      esac
    done <<EOF
$(docker ps -a --filter 'status=exited' --format '{{.ID}} {{.Names}}' 2>/dev/null || true)
EOF
  fi
  if [ -z "${ids}" ]; then
    log "no exited OpenShell containers"
    return 0
  fi
  # shellcheck disable=SC2086
  for id in ${ids}; do
    log "docker start ${id}"
    docker start "${id}" >/dev/null 2>&1 || log "WARN: docker start ${id} failed"
  done
}

sandbox_names_in_phase() {
  local phase="$1"
  if ! command -v openshell >/dev/null 2>&1; then
    return 0
  fi
  # Typical: "NAME  CREATED  PHASE" then rows. Be liberal with columns.
  openshell sandbox list 2>/dev/null | awk -v p="${phase}" '
    NR == 1 { next }
    {
      phase = $NF
      name = $1
      if (phase == p && name != "" && name != "NAME") print name
    }
  ' || true
}

start_stopped_sandboxes() {
  local name
  if ! command -v openshell >/dev/null 2>&1; then
    return 0
  fi
  while IFS= read -r name; do
    [ -n "${name}" ] || continue
    log "openshell sandbox start ${name}"
    openshell sandbox start "${name}" >/dev/null 2>&1 \
      || log "WARN: openshell sandbox start ${name} failed"
  done < <(sandbox_names_in_phase Stopped)
}

apply_phase_repair_if_needed() {
  local need_repair=0
  local names=""

  if command -v openshell >/dev/null 2>&1; then
    # Gateway may be down; list can fail — fall through to DB scan.
    names="$(sandbox_names_in_phase Error || true)"
    if [ -n "${names}" ]; then
      need_repair=1
    fi
  fi

  if [ "$need_repair" -eq 0 ] && [ -x /opt/nemoclaw-openshell-phase-repair.py ]; then
    # Dry-run: exit 0 always; look for "eligible" in output.
    if /opt/nemoclaw-openshell-phase-repair.py 2>/dev/null | grep -q 'eligible'; then
      need_repair=1
    fi
  fi

  if [ "$need_repair" -eq 0 ]; then
    log "no Error-phase repair needed"
    return 0
  fi

  log "Error-phase sandbox state detected; applying OpenShell 0.0.116 phase repair"
  gateway_stop
  if [ -x /opt/nemoclaw-openshell-phase-repair.py ]; then
    /opt/nemoclaw-openshell-phase-repair.py --apply || log "WARN: phase repair failed"
  else
    log "WARN: /opt/nemoclaw-openshell-phase-repair.py missing"
  fi
}

main() {
  log "starting"
  wait_for_docker || exit 0

  # Root user systemd needs linger for gateway units after reboot.
  if command -v loginctl >/dev/null 2>&1; then
    loginctl enable-linger root 2>/dev/null || true
  fi

  if ! command -v openshell >/dev/null 2>&1; then
    log "openshell CLI not on PATH yet (pre-onboard); starting exited containers only"
    start_exited_openshell_containers
    log "done"
    exit 0
  fi

  # Bring gateway up briefly so we can read sandbox phases, then repair offline
  # before start so it cannot re-latch Error against exited containers.
  gateway_start
  sleep 2
  apply_phase_repair_if_needed

  gateway_start
  sleep 3
  start_stopped_sandboxes
  # Containers left Stopped/exited with no openshell start still benefit from docker start.
  start_exited_openshell_containers

  log "done"
}

main "$@"
