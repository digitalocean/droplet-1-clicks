#!/bin/bash

set -euo pipefail

echo "Starting NemoClaw setup wizard"

# Packer/umask may leave this 0755; onboard requires owner-private 0700.
mkdir -p /root/.nemoclaw
chmod 700 /root/.nemoclaw

# Ensure nvm-linked nemoclaw is on PATH (interactive bashrc already does this).
export NVM_DIR="${NVM_DIR:-/root/.nvm}"
# shellcheck disable=SC1091
[ -s "$NVM_DIR/nvm.sh" ] && . "$NVM_DIR/nvm.sh"
if command -v nemoclaw >/dev/null 2>&1 && [ ! -x /usr/local/bin/nemoclaw ]; then
  ln -sfn "$(command -v nemoclaw)" /usr/local/bin/nemoclaw
fi
[ -x /usr/local/bin/nemoclaw ] && export PATH="/usr/local/bin:${PATH}"

# CVE-2026-111497: host Node is patched at Packer time; sandbox Node comes from
# a managed GHCR image and is injected in-place after onboard.
# shellcheck disable=SC1091
[ -f /etc/profile.d/nemoclaw-sandbox-node.sh ] && . /etc/profile.d/nemoclaw-sandbox-node.sh
export NODE_CVE_MIN="${NODE_CVE_MIN:-24.24.0}"

if [ -x /opt/patch-nemoclaw-sandbox-node.sh ]; then
  /opt/patch-nemoclaw-sandbox-node.sh patch "${HOME}/.nemoclaw/source"
fi

# Sandbox bridge → host.openshell.internal services (UFW INPUT). Not public.
# Always allow Docker bridge supernet for gateway + Ollama proxy (+ model router);
# also pin the live openshell-docker subnet when present.
allow_openshell_host_services_ufw() {
  local subnet port
  local -a ports

  if ! command -v ufw >/dev/null 2>&1; then
    return 0
  fi

  ports=(
    "${NEMOCLAW_GATEWAY_PORT:-8080}"
    "${NEMOCLAW_OLLAMA_PROXY_PORT:-11435}"
    "${NEMOCLAW_MODEL_ROUTER_PORT:-4000}"
  )

  for port in "${ports[@]}"; do
    # 172.16.0.0/12 covers typical Docker/OpenShell bridges (not the public internet).
    ufw allow from 172.16.0.0/12 to any port "${port}" proto tcp \
      comment 'OpenShell host service from Docker bridges' >/dev/null 2>&1 || true
  done

  if command -v docker >/dev/null 2>&1 \
    && docker network inspect openshell-docker >/dev/null 2>&1; then
    subnet="$(docker network inspect openshell-docker \
      --format '{{(index .IPAM.Config 0).Subnet}}' 2>/dev/null || true)"
    if [ -n "${subnet}" ]; then
      for port in "${ports[@]}"; do
        ufw allow from "${subnet}" to any port "${port}" proto tcp \
          comment 'OpenShell host service from openshell-docker' >/dev/null 2>&1 || true
      done
    fi
  fi
  ufw reload >/dev/null 2>&1 || true
}

# Native local inference (ollama-local / vllm-local) needs providers_v2 on the
# gateway. NemoClaw will not flip this on an existing gateway; on a 1-Click the
# customer is the admin.
enable_providers_v2_if_gateway_exists() {
  if ! command -v openshell >/dev/null 2>&1; then
    return 1
  fi
  if openshell settings set -g nemoclaw --global \
    --key providers_v2_enabled --value true --yes >/dev/null 2>&1; then
    echo "Enabled providers_v2_enabled on gateway 'nemoclaw' (local inference)."
    return 0
  fi
  return 1
}

allow_openshell_host_services_ufw
export NEMOCLAW_AUTO_FIX_FIREWALL="${NEMOCLAW_AUTO_FIX_FIREWALL:-1}"
enable_providers_v2_if_gateway_exists || true

# First boot: gateway / proxy ports are often only known mid-onboard. Refresh
# UFW + providers_v2 and resume once so fresh first-login can complete.
if ! nemoclaw onboard; then
  echo "Onboard did not finish; refreshing OpenShell UFW + providers_v2, then resuming..."
  allow_openshell_host_services_ufw
  enable_providers_v2_if_gateway_exists || true
  export NEMOCLAW_AUTO_FIX_FIREWALL="${NEMOCLAW_AUTO_FIX_FIREWALL:-1}"
  nemoclaw onboard --resume
fi

# Inject patched node binary into OpenShell sandbox only (waits for container).
if [ -x /opt/patch-nemoclaw-sandbox-node.sh ]; then
  /opt/patch-nemoclaw-sandbox-node.sh remediate-sandbox
fi

# Drop the first-login wizard hook from .bashrc, but keep nvm on PATH (MP-9353).
cp /etc/skel/.bashrc /root
{
  echo 'export NVM_DIR="$HOME/.nvm"'
  echo '[ -s "$NVM_DIR/nvm.sh" ] && . "$NVM_DIR/nvm.sh"'
} >> /root/.bashrc

# Stable node/npm for non-interactive shells that skip .bashrc.
if [ -s /root/.nvm/nvm.sh ]; then
  # shellcheck disable=SC1091
  . /root/.nvm/nvm.sh
  NODE_BIN="$(command -v node || true)"
  NPM_BIN="$(command -v npm || true)"
  if [ -n "$NODE_BIN" ] && [ -x "$NODE_BIN" ]; then
    ln -sfn "$NODE_BIN" /usr/local/bin/node
  fi
  if [ -n "$NPM_BIN" ] && [ -x "$NPM_BIN" ]; then
    ln -sfn "$NPM_BIN" /usr/local/bin/npm
  fi
fi

echo "You may now connect to your NemoClaw instance using 'nemoclaw <your sandbox> connect' and then connect to OpenClaw using 'openclaw tui'"
echo "UFW: SSH + OpenShell bridge→host :8080/:11435/:4000 (private). Public Docker -p filtered via DOCKER-USER."
