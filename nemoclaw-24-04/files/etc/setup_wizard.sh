#!/bin/bash

set -euo pipefail

echo "Starting NemoClaw setup wizard"
echo ""
echo "Stay connected until this script finishes (post-onboard steps can take several"
echo "minutes)."
echo "  • Stopped mid-onboard in this session (Ctrl-C / cancel):"
echo "      nemoclaw onboard --resume"
echo "  • SSH disconnected before setup finished: SSH again — remaining steps"
echo "    continue automatically."
echo ""

# Packer/umask may leave this 0755; onboard requires owner-private 0700.
mkdir -p /root/.nemoclaw
chmod 700 /root/.nemoclaw

mkdir -p /var/lib/digitalocean
# MOTD shows NOT COMPLETED only when this exists and the bashrc hook remains
# (setup started but not finished). Removed on successful completion.
SETUP_STARTED_STAMP="/var/lib/digitalocean/nemoclaw-setup-started"
touch "$SETUP_STARTED_STAMP"

# Written only after nemoclaw onboard exits successfully. Next SSH uses this
# stamp (not container presence) to skip interactive onboard and finish
# remaining steps (sandbox Node remediate + bashrc cleanup).
ONBOARD_DONE_STAMP="/var/lib/digitalocean/nemoclaw-onboard.done"

# Ensure nvm-linked nemoclaw is on PATH (interactive bashrc already does this).
export NVM_DIR="${NVM_DIR:-/root/.nvm}"
# shellcheck disable=SC1091
[ -s "$NVM_DIR/nvm.sh" ] && . "$NVM_DIR/nvm.sh"
# Prefer /usr/local/bin wrapper (post-onboard Node remediate) over a bare nvm
# symlink. Keep libexec pointed at the real CLI.
if command -v nemoclaw >/dev/null 2>&1; then
  mkdir -p /usr/local/libexec
  real_cli="$(command -v nemoclaw)"
  case "$real_cli" in
    /usr/local/bin/nemoclaw)
      if [ -x /usr/local/libexec/nemoclaw ]; then
        real_cli=/usr/local/libexec/nemoclaw
      fi
      ;;
  esac
  if [ -n "$real_cli" ] && [ "$real_cli" != /usr/local/bin/nemoclaw ]; then
    ln -sfn "$real_cli" /usr/local/libexec/nemoclaw
  fi
  if [ -f /opt/nemoclaw-cli-wrapper.sh ]; then
    install -m 0755 /opt/nemoclaw-cli-wrapper.sh /usr/local/bin/nemoclaw
  elif [ ! -x /usr/local/bin/nemoclaw ] && [ -x /usr/local/libexec/nemoclaw ]; then
    ln -sfn /usr/local/libexec/nemoclaw /usr/local/bin/nemoclaw
  fi
fi
[ -x /usr/local/bin/nemoclaw ] && export PATH="/usr/local/bin:${PATH}"

# CVE-2026-111497: host Node is patched at Packer time; sandbox Node comes from
# a managed GHCR image and is injected in-place after onboard.
# shellcheck disable=SC1091
[ -f /etc/profile.d/nemoclaw-sandbox-node.sh ] && . /etc/profile.d/nemoclaw-sandbox-node.sh
export NODE_CVE_MIN="${NODE_CVE_MIN:-24.24.0}"

# Allow DigitalOcean Serverless Inference (private DNS on Droplets) through
# NemoClaw custom-endpoint SSRF preflight. User-facing steps live in MOTD only.
# shellcheck disable=SC1091
[ -f /etc/profile.d/nemoclaw-do-inference.sh ] && . /etc/profile.d/nemoclaw-do-inference.sh
export NEMOCLAW_TRUSTED_PRIVATE_INFERENCE_HOSTS="${NEMOCLAW_TRUSTED_PRIVATE_INFERENCE_HOSTS:-inference.do-ai.run}"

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

# Drop the first-login .bashrc hook and restore nvm /usr/local/bin shims (MP-9353).
# Only after the full wizard succeeds — the hook keeps re-running setup on SSH
# until then, so disconnects can resume automatically.
finish_first_login_shell_setup() {
  cp /etc/skel/.bashrc /root/.bashrc
  {
    echo 'export NVM_DIR="$HOME/.nvm"'
    echo '[ -s "$NVM_DIR/nvm.sh" ] && . "$NVM_DIR/nvm.sh"'
  } >> /root/.bashrc

  # Stable node/npm for non-interactive shells that skip .bashrc.
  # nvm.sh can return non-zero in non-interactive shells; do not abort.
  if [ -s /root/.nvm/nvm.sh ]; then
    # shellcheck disable=SC1091
    . /root/.nvm/nvm.sh || true
    NODE_BIN="$(command -v node || true)"
    NPM_BIN="$(command -v npm || true)"
    if [ -n "$NODE_BIN" ] && [ -x "$NODE_BIN" ]; then
      ln -sfn "$NODE_BIN" /usr/local/bin/node
    fi
    if [ -n "$NPM_BIN" ] && [ -x "$NPM_BIN" ]; then
      ln -sfn "$NPM_BIN" /usr/local/bin/npm
    fi
  fi

  rm -f "$SETUP_STARTED_STAMP"
}

setup_incomplete_exit() {
  echo ""
  echo "Setup is not finished yet."
  if [ ! -f "$ONBOARD_DONE_STAMP" ]; then
    echo "  • Still in this session (onboard):  nemoclaw onboard --resume"
    echo "    or:                               /etc/setup_wizard.sh"
  else
    echo "  • Still in this session:            /etc/setup_wizard.sh"
  fi
  echo "  • SSH disconnected:                 SSH again — remaining steps continue"
  echo ""
  exit 1
}

mark_onboard_done() {
  mkdir -p "$(dirname "$ONBOARD_DONE_STAMP")"
  touch "$ONBOARD_DONE_STAMP"
}

# Stamp-only: do not infer "done" from openshell* containers — those can exist
# mid-onboard before inference/provider setup finishes.
# Skip wrapper post-onboard remediate; this script remediates once below.
export NEMOCLAW_WRAPPER_SKIP_REMEDIATE=1
if [ -f "$ONBOARD_DONE_STAMP" ]; then
  echo "Onboard already completed — finishing remaining first-login steps only"
  echo "(sandbox Node remediate)."
  echo ""
  allow_openshell_host_services_ufw
  enable_providers_v2_if_gateway_exists || true
else
  # Full onboard first (safe on fresh droplets). On failure, refresh UFW and
  # --resume once so a mid-onboard reconnect can continue.
  if ! nemoclaw onboard; then
    echo "Onboard did not finish; refreshing OpenShell UFW + providers_v2, then resuming..."
    allow_openshell_host_services_ufw
    enable_providers_v2_if_gateway_exists || true
    export NEMOCLAW_AUTO_FIX_FIREWALL="${NEMOCLAW_AUTO_FIX_FIREWALL:-1}"
    if ! nemoclaw onboard --resume; then
      setup_incomplete_exit
    fi
  fi
  mark_onboard_done
fi
unset NEMOCLAW_WRAPPER_SKIP_REMEDIATE

# Inject patched node binary into OpenShell sandbox only (waits for container).
# Keep the bashrc hook on failure so the next SSH retries remediate only.
if [ -x /opt/patch-nemoclaw-sandbox-node.sh ]; then
  if ! /opt/patch-nemoclaw-sandbox-node.sh remediate-sandbox; then
    setup_incomplete_exit
  fi
fi

finish_first_login_shell_setup

echo "Use the Launch / Connect lines printed by onboard for your agent (opens the agent TUI)."
echo "Later: nemoclaw list   then   nemoclaw launch <sandbox>"
echo "  (aliases: nemohermes, nemo-deepagents — same sandboxes)"
echo "UFW: SSH + OpenShell bridge→host :8080/:11435/:4000 (private). Public Docker -p filtered via DOCKER-USER."
