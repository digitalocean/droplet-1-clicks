#!/bin/sh
# Allow OpenShell sandbox bridge → host services (UFW INPUT).
# MP-9290: UFW default-deny must not break host.openshell.internal reachability.
# This is NOT a public expose — source is Docker bridge RFC1918 only (172.16.0.0/12).
#
# Ports (defaults; override via env):
#   NEMOCLAW_GATEWAY_PORT       OpenShell gateway          (8080)
#   NEMOCLAW_OLLAMA_PROXY_PORT  Ollama auth proxy          (11435)
#   NEMOCLAW_MODEL_ROUTER_PORT  Model Router (if used)     (4000)

set -e

SUPERNET="${OPENSHELL_BRIDGE_SUPERNET:-172.16.0.0/12}"
GATEWAY_PORT="${NEMOCLAW_GATEWAY_PORT:-8080}"
OLLAMA_PROXY_PORT="${NEMOCLAW_OLLAMA_PROXY_PORT:-11435}"
MODEL_ROUTER_PORT="${NEMOCLAW_MODEL_ROUTER_PORT:-4000}"

for port in "${GATEWAY_PORT}" "${OLLAMA_PROXY_PORT}" "${MODEL_ROUTER_PORT}"; do
  ufw allow from "${SUPERNET}" to any port "${port}" proto tcp \
    comment "OpenShell host service from Docker bridges" || true
done

ufw reload
