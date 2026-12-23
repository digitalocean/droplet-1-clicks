#!/bin/bash
# DigitalOcean 1-Click wrapper around the real nvm-linked nemoclaw CLI.
#
# Managed GHCR sandbox images can ship Node below NODE_CVE_MIN. First-login
# setup_wizard remediates after onboard, but users who later run
# `nemoclaw onboard` (extra agents) would otherwise keep a vulnerable Node.
# After a successful onboard, inject the patched binary into all OpenShell
# sandboxes. Set NEMOCLAW_WRAPPER_SKIP_REMEDIATE=1 when the caller (e.g.
# setup_wizard) will remediate itself.
set -euo pipefail

REAL_CLI="${NEMOCLAW_REAL_CLI:-/usr/local/libexec/nemoclaw}"

if [ ! -x "$REAL_CLI" ]; then
  echo "ERROR: real nemoclaw CLI not found at ${REAL_CLI}" >&2
  exit 127
fi

"$REAL_CLI" "$@"
status=$?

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
