#!/bin/bash
# Sync /var/lib/digitalocean/application.info (+ sidecar pins) with installed
# Pi-hole Core / Web / FTL versions. Used after first-boot finalize and by
# /opt/update-pi-hole-vpn.sh so Marketplace autoupdate sees current Core.
set -euo pipefail
export PATH="/usr/local/sbin:/usr/local/bin:/usr/sbin:/usr/bin:/sbin:/bin"

INFO=/var/lib/digitalocean/application.info
mkdir -p /var/lib/digitalocean

strip_v() {
  printf '%s' "${1:-}" | sed 's/^v//' | tr -d '[:space:]'
}

set_kv() {
  local key="$1"
  local val="$2"
  local file="$3"
  if [ ! -f "${file}" ]; then
    printf '%s="%s"\n' "${key}" "${val}" > "${file}"
    return 0
  fi
  if grep -q "^${key}=" "${file}"; then
    sed -i "s|^${key}=.*|${key}=\"${val}\"|" "${file}"
  else
    printf '%s="%s"\n' "${key}" "${val}" >> "${file}"
  fi
}

core=""
web=""
ftl=""

# Prefer live versions after install/update.
if command -v pihole >/dev/null 2>&1; then
  # Ensure /etc/pihole/versions is populated when possible (best-effort).
  pihole updatechecker >/dev/null 2>&1 || true
  ver_out="$(pihole -v 2>/dev/null || true)"
  core="$(printf '%s\n' "${ver_out}" | sed -n 's/^Core version is \([^ ]*\).*/\1/p' | head -1)"
  web="$(printf '%s\n' "${ver_out}" | sed -n 's/^Web version is \([^ ]*\).*/\1/p' | head -1)"
  ftl="$(printf '%s\n' "${ver_out}" | sed -n 's/^FTL version is \([^ ]*\).*/\1/p' | head -1)"
fi

if [ -z "${ftl}" ] && command -v pihole-FTL >/dev/null 2>&1; then
  ftl="$(pihole-FTL tag 2>/dev/null || pihole-FTL version 2>/dev/null || true)"
fi

# Fall back to bake-time sidecars / existing application.info.
if [ -z "${core}" ] && [ -f /var/lib/digitalocean/pihole-target-version ]; then
  core="$(tr -d '[:space:]' </var/lib/digitalocean/pihole-target-version)"
fi
if [ -z "${ftl}" ] && [ -f /var/lib/digitalocean/pihole-ftl-version ]; then
  ftl="$(tr -d '[:space:]' </var/lib/digitalocean/pihole-ftl-version)"
fi
if [ -z "${web}" ] && [ -f /var/lib/digitalocean/pihole-web-version ]; then
  web="$(tr -d '[:space:]' </var/lib/digitalocean/pihole-web-version)"
fi
if [ -z "${core}" ] && [ -f "${INFO}" ]; then
  core="$(sed -n 's/^application_version="//p' "${INFO}" | sed 's/"$//')"
fi

core="$(strip_v "${core}")"
web="$(strip_v "${web}")"
ftl="$(strip_v "${ftl}")"

if [ -z "${core}" ]; then
  echo "ERROR: could not determine Pi-hole Core version; refusing to leave application.info stale" >&2
  exit 1
fi

if [ ! -f "${INFO}" ]; then
  {
    echo "application_name=\"Pi-hole VPN\""
    echo "application_version=\"${core}\""
  } > "${INFO}"
fi

set_kv application_version "${core}" "${INFO}"
[ -n "${ftl}" ] && set_kv ftl_version "${ftl}" "${INFO}"
[ -n "${web}" ] && set_kv web_version "${web}" "${INFO}"

# Keep sidecar pins aligned for retries / docs.
printf '%s\n' "${core}" >/var/lib/digitalocean/pihole-target-version
[ -n "${ftl}" ] && printf '%s\n' "${ftl}" >/var/lib/digitalocean/pihole-ftl-version
[ -n "${web}" ] && printf '%s\n' "${web}" >/var/lib/digitalocean/pihole-web-version

echo "Synced application.info: application_version=${core} ftl_version=${ftl:-n/a} web_version=${web:-n/a}"
