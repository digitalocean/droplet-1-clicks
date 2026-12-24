#!/bin/bash
# DigitalOcean 1-Click wrapper around the real nvm-linked nemoclaw CLI.
#
# Managed GHCR sandbox images can ship Node below NODE_CVE_MIN. First-login
# setup_wizard remediates after onboard, but users who later run
# `nemoclaw onboard` (extra agents) would otherwise keep a vulnerable Node.
# After a successful onboard, inject the patched binary into all OpenShell
# sandboxes. Set NEMOCLAW_WRAPPER_SKIP_REMEDIATE=1 when the caller (e.g.
# setup_wizard) will remediate itself.
#
# Also: on launch/start/connect failure, if any sandbox is in OpenShell Error
# (common after host reboot on 0.0.116), run reboot recovery once and retry.
# Do not tee/capture stdio — `nemoclaw launch` is an interactive TUI.
set -euo pipefail

REAL_CLI="${NEMOCLAW_REAL_CLI:-/usr/local/libexec/nemoclaw}"

if [ ! -x "$REAL_CLI" ]; then
  echo "ERROR: real nemoclaw CLI not found at ${REAL_CLI}" >&2
  exit 127
fi

sandbox_in_error() {
  command -v openshell >/dev/null 2>&1 || return 1
  openshell sandbox list 2>/dev/null | awk '
    NR == 1 { next }
    $NF == "Error" { found = 1; exit }
    END { exit !found }
  '
}

maybe_reboot_recover_retry() {
  local cmd="${1:-}"
  case "$cmd" in
    launch|start|connect) ;;
    *) return 1 ;;
  esac
  if [ "${NEMOCLAW_WRAPPER_SKIP_REBOOT_RECOVER:-}" = "1" ]; then
    return 1
  fi
  if [ ! -x /opt/nemoclaw-reboot-recover.sh ]; then
    return 1
  fi
  sandbox_in_error
}

set +e
"$REAL_CLI" "$@"
status=$?
set -e

if [ "$status" -ne 0 ] && maybe_reboot_recover_retry "${1:-}"; then
  echo ""
  echo "Sandbox reported Error (often after host reboot). Running OpenShell recovery..."
  /opt/nemoclaw-reboot-recover.sh || true
  echo "Retrying: nemoclaw $*"
  set +e
  NEMOCLAW_WRAPPER_SKIP_REBOOT_RECOVER=1 "$REAL_CLI" "$@"
  status=$?
  set -e
fi

if [ "$status" -ne 0 ]; then
  exit "$status"
fi

if [ "${1:-}" = "onboard" ] \
  && [ "${NEMOCLAW_WRAPPER_SKIP_REMEDIATE:-}" != "1" ] \
  && [ -x /opt/patch-nemoclaw-sandbox-node.sh ]; then
  echo ""
  echo "Remediating OpenShell sandbox Node (CVE floor) after onboard..."
  /opt/patch-nemoclaw-sandbox-node.sh remediate-sandbox
fi

exit "$status"
