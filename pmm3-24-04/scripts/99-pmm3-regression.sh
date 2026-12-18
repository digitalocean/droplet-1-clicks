#!/bin/bash
# Build-time checks for PMM3 image pin + MP-9247 UFW/DOCKER-USER.
set -euo pipefail

: "${application_version:?application_version must be set}"

SCRIPT_DIR=$(cd "$(dirname "$0")" && pwd)
PMM_DIR=$(cd "${SCRIPT_DIR}/.." && pwd)

DEFAULT_ONBOOT="/var/lib/cloud/scripts/per-instance/01-setup-pmm3.sh"

resolve_file() {
  local primary=$1
  local alt=$2
  if [ -f "${primary}" ]; then
    printf '%s' "${primary}"
  elif [ -n "${alt}" ] && [ -f "${alt}" ]; then
    printf '%s' "${alt}"
  else
    echo "regression: missing file (expected ${primary} or ${alt})" >&2
    exit 1
  fi
}

ONBOOT=$(resolve_file "${DEFAULT_ONBOOT}" "${PMM_DIR}/files/var/lib/cloud/scripts/per-instance/01-setup-pmm3.sh")
bash -n "${ONBOOT}"

if ! docker ps --format '{{.Names}}' | grep -qx pmm-server; then
  echo "regression: pmm-server container not running during build" >&2
  exit 1
fi

PMM_IMAGE=$(docker inspect --format '{{.Config.Image}}' pmm-server 2>/dev/null || true)
if [ "${PMM_IMAGE}" != "percona/pmm-server:${application_version}" ]; then
  echo "regression: pmm-server image is '${PMM_IMAGE:-none}', expected percona/pmm-server:${application_version}" >&2
  exit 1
fi

if ! docker exec pmm-server test -f /srv/nginx/certificate.crt 2>/dev/null; then
  echo "regression: PMM certificate not present after install" >&2
  exit 1
fi

READY_CODE=$(curl -ksS -o /dev/null -w '%{http_code}' --connect-timeout 5 --max-time 15 \
  "https://127.0.0.1:443/v1/readyz" 2>/dev/null || echo "000")
if [ "${READY_CODE}" != "200" ]; then
  echo "regression: /v1/readyz returned '${READY_CODE}', expected 200" >&2
  exit 1
fi

# MP-9247: DOCKER-USER + intended public ports only (host 443 → container 8443).
if ! grep -q '^# BEGIN UFW AND DOCKER$' /etc/ufw/after.rules; then
  echo "regression: DOCKER-USER block missing from /etc/ufw/after.rules" >&2
  exit 1
fi

# get-pmm.sh publishes -p <host>:8443; default host port is 443.
PMM_PUBLISH=$(docker port pmm-server 8443/tcp 2>/dev/null || true)
if ! printf '%s\n' "${PMM_PUBLISH}" | grep -Eq '[:,]443$'; then
  echo "regression: pmm-server does not publish container 8443 on host :443 (got: ${PMM_PUBLISH:-none})" >&2
  docker port pmm-server >&2 || true
  exit 1
fi

UFW_STATUS=$(ufw status verbose 2>/dev/null || ufw status 2>/dev/null || true)
if ! printf '%s\n' "${UFW_STATUS}" | grep -Eq '^443/tcp[[:space:]]+ALLOW'; then
  echo "regression: UFW does not allow INPUT 443/tcp" >&2
  printf '%s\n' "${UFW_STATUS}" >&2
  exit 1
fi

if ! printf '%s\n' "${UFW_STATUS}" | grep -E 'ALLOW FWD' | grep -q '8443/tcp'; then
  echo "regression: UFW route allow missing for container port 8443 (host :443)" >&2
  printf '%s\n' "${UFW_STATUS}" >&2
  exit 1
fi

if printf '%s\n' "${UFW_STATUS}" | grep -Eq '^80/tcp[[:space:]]+ALLOW'; then
  echo "regression: UFW unexpectedly allows port 80/tcp (PMM is HTTPS-only)" >&2
  printf '%s\n' "${UFW_STATUS}" >&2
  exit 1
fi

if printf '%s\n' "${UFW_STATUS}" | grep -Eq '^237[56]/tcp[[:space:]]+ALLOW'; then
  echo "regression: UFW unexpectedly allows Docker API ports 2375/2376" >&2
  printf '%s\n' "${UFW_STATUS}" >&2
  exit 1
fi

echo "pmm3-24-04 regression checks ok (MP-9247 UFW, ${application_version})"
