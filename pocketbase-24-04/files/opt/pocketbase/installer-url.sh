#!/bin/bash
# Print a browser-ready first-superuser installer URL (Caddy on :80).
# PocketBase logs http://127.0.0.1:8090/...; rewrite to the droplet public IP.
set -euo pipefail

LOG="${POCKETBASE_LOG:-/var/log/errors.log}"
myip="$(hostname -I | awk '{print $1}')"

if [[ -z "${myip}" ]]; then
  echo "Could not determine droplet IP." >&2
  exit 1
fi

if [[ ! -f "${LOG}" ]]; then
  echo "PocketBase log not found at ${LOG}." >&2
  exit 1
fi

# Upstream has used both pbinstal and pbinstall in the path.
raw="$(grep -Eo 'https?://127\.0\.0\.1:8090/_/#/pbinstal[^[:space:]]*' "${LOG}" | tail -n1 || true)"

if [[ -z "${raw}" ]]; then
  echo "No installer URL in ${LOG}." >&2
  echo "If you have not created a superuser yet, run: sudo systemctl restart pocketbase" >&2
  echo "then run this command again within ~30 minutes." >&2
  exit 1
fi

echo "${raw/http:\/\/127.0.0.1:8090/http://${myip}}"
