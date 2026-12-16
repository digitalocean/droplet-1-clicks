#!/bin/bash
set -euo pipefail

require_installed() {
  local f=$1
  if [ ! -f "${f}" ]; then
    echo "regression: missing ${f}" >&2
    exit 1
  fi
  printf '%s' "${f}"
}

ALPN_LIB=$(require_installed "/var/lib/digitalocean/nginx2root-alpn-check.sh")
MITIGATE=$(require_installed "/opt/digitalocean_discourse/mitigate-nginx2root.sh")
TEMPLATE_CHK=$(require_installed "/opt/digitalocean_discourse/discourse-template-nginx2root-checks.py")
VERIFY=$(require_installed "/opt/digitalocean_discourse/verify-container-nginx2root.sh")
SETUP=$(require_installed "/opt/digitalocean_discourse/setup_discourse.sh")
WEB_SSL=$(require_installed "/var/discourse/templates/web.ssl.template.yml")
WEB_TEMPLATE=$(require_installed "/var/discourse/templates/web.template.yml")
DO_TEMPLATE=$(require_installed "/var/discourse/templates/digitalocean-nginx2root.template.yml")
SAMPLES=$(require_installed "/var/discourse/samples/standalone.yml")

# Packer uploads scripts to a temp dir (sibling sources may be absent).
# Prefer bake-time installed copies, then repo layout; else live UFW state.
SCRIPT_DIR=$(cd "$(dirname "$0")" && pwd)
DISCOURSE_DIR=$(cd "${SCRIPT_DIR}/.." && pwd)

UFW_SCRIPT=""
for candidate in \
  /opt/digitalocean_discourse/020-ufw.sh \
  "${SCRIPT_DIR}/020-ufw.sh" \
  "${DISCOURSE_DIR}/scripts/020-ufw.sh"; do
  if [ -f "${candidate}" ]; then
    UFW_SCRIPT="${candidate}"
    break
  fi
done
if [ -z "${UFW_SCRIPT}" ] && [ -f "${DISCOURSE_DIR}/template.json" ]; then
  echo "regression: missing ${DISCOURSE_DIR}/scripts/020-ufw.sh (required by template.json)" >&2
  exit 1
fi

MOTD=""
for candidate in \
  /etc/update-motd.d/99-one-click \
  "${DISCOURSE_DIR}/files/etc/update-motd.d/99-one-click"; do
  if [ -f "${candidate}" ]; then
    MOTD="${candidate}"
    break
  fi
done

LISTING=""
for candidate in \
  /var/lib/digitalocean/listing.md \
  "${DISCOURSE_DIR}/listing.md"; do
  if [ -f "${candidate}" ]; then
    LISTING="${candidate}"
    break
  fi
done

HELPER=""
for candidate in \
  /var/lib/digitalocean/install-ufw-docker-user.sh \
  "${DISCOURSE_DIR}/../common/files/var/lib/digitalocean/install-ufw-docker-user.sh"; do
  if [ -f "${candidate}" ]; then
    HELPER="${candidate}"
    break
  fi
done

# On a provisioned image, listing + MOTD must be present so MP-9280/UFW docs are checked.
if [ -f /opt/digitalocean_discourse/setup_discourse.sh ]; then
  if [ -z "${LISTING}" ]; then
    echo "regression: missing /var/lib/digitalocean/listing.md (Packer must provision discourse-24-04/listing.md)" >&2
    exit 1
  fi
  if [ -z "${MOTD}" ]; then
    echo "regression: missing /etc/update-motd.d/99-one-click" >&2
    exit 1
  fi
  if [ -z "${UFW_SCRIPT}" ] && [ ! -f /etc/ufw/after.rules ]; then
    echo "regression: missing installed 020-ufw.sh and /etc/ufw/after.rules" >&2
    exit 1
  fi
fi

bash -n "${MITIGATE}"
bash -n "${VERIFY}"
bash -n "${SETUP}"
python3 -m py_compile "${TEMPLATE_CHK}"
# shellcheck source=/dev/null
source "${ALPN_LIB}"

if nginx_config_enables_http2 "${WEB_SSL}"; then
  echo "regression: web.ssl.template.yml must not enable HTTP/2 (listen http2 or http2 on)" >&2
  exit 1
fi

if grep -v '^[[:space:]]*#' "${DO_TEMPLATE}" | grep -E '^[[:space:]]*listen.*http2' >/dev/null; then
  echo "regression: digitalocean template must not add http2 listen lines" >&2
  exit 1
fi

for needle in 00-digitalocean-http2-off.conf digitalocean-nginx2root-apply after_ssl; do
  if ! grep -F "${needle}" "${DO_TEMPLATE}" >/dev/null; then
    echo "regression: digitalocean template missing ${needle}" >&2
    exit 1
  fi
done

if [ ! -x "${VERIFY}" ]; then
  echo "regression: verify-container-nginx2root.sh must be executable" >&2
  exit 1
fi

if ! grep -F verify-container-nginx2root.sh "${SETUP}" >/dev/null; then
  echo "regression: setup_discourse.sh must run container nginx2root verification" >&2
  exit 1
fi

if ! grep -q 'digitalocean-nginx2root.template.yml' "${SAMPLES}"; then
  echo "regression: samples/standalone.yml must list digitalocean-nginx2root.template.yml" >&2
  exit 1
fi

sample_count=$(grep -c 'digitalocean-nginx2root.template.yml' "${SAMPLES}" || true)
if [ "${sample_count}" -gt 1 ]; then
  echo "regression: samples/standalone.yml lists digitalocean template more than once" >&2
  exit 1
fi

python3 "${TEMPLATE_CHK}" \
  "${WEB_SSL}" \
  /var/discourse/templates/web.letsencrypt.ssl.template.yml \
  "${WEB_TEMPLATE}" \
  "${DO_TEMPLATE}"

if command -v python3 >/dev/null 2>&1; then
  if ! python3 -c 'import yaml' 2>/dev/null; then
    echo "regression: python3-yaml required to validate Discourse templates" >&2
    exit 1
  fi
  for yml in "${WEB_SSL}" "${DO_TEMPLATE}"; do
    python3 -c 'import yaml,sys; yaml.safe_load(open(sys.argv[1]))' "${yml}"
  done
  le_ssl=/var/discourse/templates/web.letsencrypt.ssl.template.yml
  if [ -f "${le_ssl}" ]; then
    python3 -c 'import yaml,sys; yaml.safe_load(open(sys.argv[1]))' "${le_ssl}"
  fi
fi

# MP-9247 / MP-9286: DOCKER-USER + only intended public ports (80/443).
strip_shell_comments() {
  awk '{ sub(/#.*/, ""); print }' "$1"
}

if [ -n "${UFW_SCRIPT}" ]; then
  if ! sh -n "${UFW_SCRIPT}"; then
    echo "regression: sh -n failed for ${UFW_SCRIPT}" >&2
    exit 1
  fi
  if ! grep -q 'install-ufw-docker-user.sh' "${UFW_SCRIPT}"; then
    echo "regression: 020-ufw.sh must install DOCKER-USER via install-ufw-docker-user.sh" >&2
    exit 1
  fi
  if ! grep -qE 'ufw allow 80/tcp' "${UFW_SCRIPT}"; then
    echo "regression: 020-ufw.sh must allow HTTP 80" >&2
    exit 1
  fi
  if ! grep -qE 'ufw allow 443/tcp' "${UFW_SCRIPT}"; then
    echo "regression: 020-ufw.sh must allow HTTPS 443" >&2
    exit 1
  fi
  if ! grep -qE 'ufw route allow proto tcp from any to any port 80' "${UFW_SCRIPT}"; then
    echo "regression: 020-ufw.sh must route allow container port 80" >&2
    exit 1
  fi
  if ! grep -qE 'ufw route allow proto tcp from any to any port 443' "${UFW_SCRIPT}"; then
    echo "regression: 020-ufw.sh must route allow container port 443" >&2
    exit 1
  fi
  # No accidental public allows beyond SSH / 80 / 443
  if strip_shell_comments "${UFW_SCRIPT}" | grep -qE 'ufw allow[[:space:]]+(2375|2376|3000|5432|6379|8080)'; then
    echo "regression: 020-ufw.sh must not allow unintended public ports" >&2
    exit 1
  fi
elif [ -f /etc/ufw/after.rules ]; then
  if ! grep -q 'DOCKER-USER' /etc/ufw/after.rules; then
    echo "regression: /etc/ufw/after.rules missing DOCKER-USER (020-ufw.sh must run first)" >&2
    exit 1
  fi
  if command -v ufw >/dev/null 2>&1; then
    # Prefer verbose so ALLOW FWD (ufw route allow) lines are visible.
    ufw_status=$(ufw status verbose 2>/dev/null || ufw status || true)
    if ! printf '%s\n' "${ufw_status}" | grep -qE '^[[:space:]]*80(/tcp)?[[:space:]]+ALLOW IN'; then
      echo "regression: ufw status must allow 80 (INPUT)" >&2
      exit 1
    fi
    if ! printf '%s\n' "${ufw_status}" | grep -qE '^[[:space:]]*443(/tcp)?[[:space:]]+ALLOW IN'; then
      echo "regression: ufw status must allow 443 (INPUT)" >&2
      exit 1
    fi
    # DOCKER-USER path requires matching route allows on container ports.
    if ! printf '%s\n' "${ufw_status}" | grep -qE '^[[:space:]]*80(/tcp)?[[:space:]]+ALLOW FWD'; then
      echo "regression: ufw status must route-allow (ALLOW FWD) container port 80" >&2
      exit 1
    fi
    if ! printf '%s\n' "${ufw_status}" | grep -qE '^[[:space:]]*443(/tcp)?[[:space:]]+ALLOW FWD'; then
      echo "regression: ufw status must route-allow (ALLOW FWD) container port 443" >&2
      exit 1
    fi
    if printf '%s\n' "${ufw_status}" | grep -qE '^[[:space:]]*(2375|2376|3000|5432|6379|8080)(/tcp)?[[:space:]]+(ALLOW|LIMIT)'; then
      echo "regression: ufw status must not allow unintended public ports" >&2
      exit 1
    fi
  fi
else
  echo "regression: neither 020-ufw.sh source nor /etc/ufw/after.rules available for DOCKER-USER checks" >&2
  exit 1
fi

if [ -n "${HELPER}" ]; then
  if ! sh -n "${HELPER}"; then
    echo "regression: sh -n failed for ${HELPER}" >&2
    exit 1
  fi
  if ! grep -q 'BEGIN UFW AND DOCKER' "${HELPER}"; then
    echo "regression: install-ufw-docker-user.sh must install DOCKER-USER block" >&2
    exit 1
  fi
fi

if [ -n "${MOTD}" ]; then
  if ! grep -qi 'DOCKER-USER' "${MOTD}"; then
    echo "regression: MOTD must document DOCKER-USER filtering for Docker publishes" >&2
    exit 1
  fi
  if ! grep -qi 'ufw route allow' "${MOTD}"; then
    echo "regression: MOTD must document ufw route allow for extra publishes" >&2
    exit 1
  fi
  if ! grep -qi 'Discourse ID' "${MOTD}"; then
    echo "regression: MOTD must mention Discourse ID login (SMTP skip path)" >&2
    exit 1
  fi
fi

if [ -n "${LISTING}" ]; then
  if ! grep -qi 'DOCKER-USER' "${LISTING}"; then
    echo "regression: listing.md must document DOCKER-USER filtering" >&2
    exit 1
  fi
  if ! grep -qi 'ufw route allow' "${LISTING}"; then
    echo "regression: listing.md must document ufw route allow for extra publishes" >&2
    exit 1
  fi
  # MP-9280: Getting Started must match current discourse-setup wizard.
  if ! grep -qi 'Discourse ID' "${LISTING}"; then
    echo "regression: listing.md must document Discourse ID login when SMTP is skipped" >&2
    exit 1
  fi
  if ! grep -qiE 'skip.*SMTP|SMTP.*skip|optional' "${LISTING}"; then
    echo "regression: listing.md must document optional/skippable SMTP" >&2
    exit 1
  fi
  # Outdated wizard copy from pre-Discourse-ID Marketplace listing.
  if grep -qiE 'enter your email address to receive Lets?Encrypt|Maxmind license key if you have one' "${LISTING}"; then
    echo "regression: listing.md must not document removed Let's Encrypt email / Maxmind prompts" >&2
    exit 1
  fi
  if grep -qiE 'Pressing the Register button|Press the Register button|single button:.*Register' "${LISTING}"; then
    echo "regression: listing.md must not instruct users to press a Register button" >&2
    exit 1
  fi
fi

if ! grep -qi 'Discourse ID' "${SETUP}"; then
  echo "regression: setup_discourse.sh must mention Discourse ID when SMTP is skipped" >&2
  exit 1
fi
if ! grep -qi 'SMTP' "${SETUP}"; then
  echo "regression: setup_discourse.sh must mention SMTP" >&2
  exit 1
fi

if [ -f "${DISCOURSE_DIR}/template.json" ]; then
  if grep -q '014-ufw-http.sh' "${DISCOURSE_DIR}/template.json"; then
    echo "regression: template.json must use discourse 020-ufw.sh, not 014-ufw-http.sh" >&2
    exit 1
  fi
  if ! grep -q 'discourse-24-04/scripts/020-ufw.sh' "${DISCOURSE_DIR}/template.json"; then
    echo "regression: template.json must run discourse-24-04/scripts/020-ufw.sh" >&2
    exit 1
  fi
fi

echo "discourse-24-04 regression checks ok (CVE-2026-123007 + MP-9247 DOCKER-USER + MP-9280 docs)"
