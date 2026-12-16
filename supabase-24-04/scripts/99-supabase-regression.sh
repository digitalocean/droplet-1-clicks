#!/bin/bash
# Build-time checks for Supabase CVE-2026-123007 + MP-9240 localhost publishes
# + MP-9247 DOCKER-USER / UFW.
set -euo pipefail

: "${application_version:?application_version must be set}"

SCRIPT_DIR=$(cd "$(dirname "$0")" && pwd)
SUPABASE_DIR=$(cd "${SCRIPT_DIR}/.." && pwd)

COMPOSE_DIR="/srv/supabase/supabase/docker"
ENV_FILE="${COMPOSE_DIR}/.env"
COMPOSE_FILE="${COMPOSE_DIR}/docker-compose.yml"
PORTS_OVERRIDE="${COMPOSE_DIR}/docker-compose.override.yml"
COMPOSE_ARGS=(-f docker-compose.yml -f docker-compose.override.yml)

DEFAULT_SSL_TEMPLATE="/var/supabase/supabase_ssl"
DEFAULT_MITIGATE="/var/lib/digitalocean/mitigate-nginx2root.sh"
DEFAULT_PORTS_SRC="/var/lib/digitalocean/docker-compose.do-ports.yml"
DEFAULT_ALPN="/var/lib/digitalocean/nginx2root-alpn-check.sh"
DEFAULT_ONBOOT="/var/lib/cloud/scripts/per-instance/001_onboot"
DEFAULT_SETUP_DBAAS="/var/lib/digitalocean/setup-dbaas.sh"
DEFAULT_NGX="/etc/nginx/sites-available/supabase"
DEFAULT_MOTD="/etc/update-motd.d/99-one-click"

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

SSL_TEMPLATE=$(resolve_file "${DEFAULT_SSL_TEMPLATE}" "${SUPABASE_DIR}/files/var/supabase/supabase_ssl")
MITIGATE=$(resolve_file "${DEFAULT_MITIGATE}" "${SUPABASE_DIR}/files/var/lib/digitalocean/mitigate-nginx2root.sh")
PORTS_SRC=$(resolve_file "${DEFAULT_PORTS_SRC}" "${SUPABASE_DIR}/files/var/lib/digitalocean/docker-compose.do-ports.yml")
ALPN_LIB=$(resolve_file "${DEFAULT_ALPN}" "${SUPABASE_DIR}/../common/files/var/lib/digitalocean/nginx2root-alpn-check.sh")
ONBOOT=$(resolve_file "${DEFAULT_ONBOOT}" "${SUPABASE_DIR}/files/var/lib/cloud/scripts/per-instance/001_onboot")
SETUP_DBAAS=$(resolve_file "${DEFAULT_SETUP_DBAAS}" "${SUPABASE_DIR}/files/var/lib/digitalocean/setup-dbaas.sh")
NGX_SITE=$(resolve_file "${DEFAULT_NGX}" "${SUPABASE_DIR}/files/etc/nginx/sites-available/supabase")
MOTD=$(resolve_file "${DEFAULT_MOTD}" "${SUPABASE_DIR}/files/etc/update-motd.d/99-one-click")

if command -v shellcheck >/dev/null 2>&1; then
  shellcheck -x "${MITIGATE}" "${ALPN_LIB}"
else
  echo "regression: skipping shellcheck (not installed)"
fi

bash -n "${ONBOOT}"
sh -n "${MOTD}"

# shellcheck source=/dev/null
source "${ALPN_LIB}"

if [ ! -f "${ENV_FILE}" ]; then
  echo "regression: missing ${ENV_FILE} (Supabase clone step should create it)" >&2
  exit 1
fi

if [ ! -d /srv/supabase/supabase/.git ]; then
  echo "regression: missing /srv/supabase/supabase clone" >&2
  exit 1
fi

if [ ! -f "${PORTS_OVERRIDE}" ]; then
  echo "regression: missing ${PORTS_OVERRIDE} (011-supabase.sh should install it)" >&2
  exit 1
fi

checked_out=$(git -C /srv/supabase/supabase describe --tags --exact-match 2>/dev/null || true)
if [ "${checked_out}" != "${application_version}" ]; then
  echo "regression: checked out ${checked_out:-unknown} != application_version ${application_version}" >&2
  exit 1
fi

# MP-9240: override must force localhost publishes (not append 0.0.0.0).
if ! grep -q 'ports: !override' "${PORTS_OVERRIDE}"; then
  echo "regression: ${PORTS_OVERRIDE} must use ports: !override" >&2
  exit 1
fi
if ! grep -q '127\.0\.0\.1:\${KONG_HTTP_PORT' "${PORTS_OVERRIDE}"; then
  echo "regression: ${PORTS_OVERRIDE} must bind Kong HTTP to 127.0.0.1" >&2
  exit 1
fi
if ! grep -q '127\.0\.0\.1:\${KONG_HTTPS_PORT' "${PORTS_OVERRIDE}"; then
  echo "regression: ${PORTS_OVERRIDE} must bind Kong HTTPS to 127.0.0.1" >&2
  exit 1
fi
# Session pooler host port must be fixed 5432 (not ${POSTGRES_PORT}) so DBaaS
# rewriting POSTGRES_PORT to the Managed DB port does not break the publish.
if ! grep -qE '127\.0\.0\.1:5432:5432' "${PORTS_OVERRIDE}"; then
  echo "regression: ${PORTS_OVERRIDE} must bind pooler session port 127.0.0.1:5432:5432" >&2
  exit 1
fi
if grep -q '127\.0\.0\.1:\${POSTGRES_PORT' "${PORTS_OVERRIDE}"; then
  echo "regression: ${PORTS_OVERRIDE} must not use \${POSTGRES_PORT} for pooler host bind (breaks DBaaS)" >&2
  exit 1
fi
if ! grep -q '127\.0\.0\.1:\${POOLER_PROXY_PORT_TRANSACTION' "${PORTS_OVERRIDE}"; then
  echo "regression: ${PORTS_OVERRIDE} must bind pooler transaction port to 127.0.0.1" >&2
  exit 1
fi
if ! grep -q 'docker-compose.override.yml' "${ONBOOT}"; then
  echo "regression: 001_onboot must apply docker-compose.override.yml" >&2
  exit 1
fi
if ! grep -q 'docker-compose.override.yml' "${MITIGATE}"; then
  echo "regression: mitigate-nginx2root.sh must apply docker-compose.override.yml when recreating Kong" >&2
  exit 1
fi
# MOTD tells operators to re-run setup-dbaas.sh; that script must include the override.
if ! grep -q 'setup-dbaas.sh' "${MOTD}"; then
  echo "regression: MOTD must mention setup-dbaas.sh for DBaaS recovery" >&2
  exit 1
fi
# MP-9247: MOTD must document DOCKER-USER filtering for published ports.
if ! grep -q 'DOCKER-USER' "${MOTD}"; then
  echo "regression: MOTD must mention DOCKER-USER (MP-9247)" >&2
  exit 1
fi
if ! grep -q 'ufw route allow' "${MOTD}"; then
  echo "regression: MOTD must mention ufw route allow for extra Docker publishes" >&2
  exit 1
fi

# MP-9247 / MP-9297: verify DOCKER-USER was installed by 014-ufw-supabase.sh.
# Do not resolve 014-ufw-supabase.sh via SCRIPT_DIR — Packer runs this from /tmp
# and the sibling provisioner script is not left on the droplet.
INSTALL_UFW_DOCKER=$(resolve_file "/var/lib/digitalocean/install-ufw-docker-user.sh" \
  "${SUPABASE_DIR}/../common/files/var/lib/digitalocean/install-ufw-docker-user.sh")
if [ ! -f "${INSTALL_UFW_DOCKER}" ]; then
  echo "regression: missing install-ufw-docker-user.sh (required by 014-ufw-supabase.sh)" >&2
  exit 1
fi
if [ ! -f /etc/ufw/after.rules ]; then
  echo "regression: missing /etc/ufw/after.rules" >&2
  exit 1
fi
if ! grep -q '^# BEGIN UFW AND DOCKER$' /etc/ufw/after.rules; then
  echo "regression: /etc/ufw/after.rules missing DOCKER-USER block (014-ufw-supabase.sh should install it)" >&2
  exit 1
fi
if [ -f /etc/default/ufw ] && grep -qE '^DEFAULT_FORWARD_POLICY=["'\'']?ACCEPT["'\'']?$' /etc/default/ufw; then
  echo "regression: DEFAULT_FORWARD_POLICY must not be ACCEPT (MP-9247)" >&2
  exit 1
fi
if command -v ufw >/dev/null 2>&1; then
  ufw_status=$(ufw status 2>/dev/null || true)
  if echo "${ufw_status}" | grep -qE '\b237[56]/tcp\b'; then
    echo "regression: UFW must not allow Docker API ports 2375/2376" >&2
    echo "${ufw_status}" >&2
    exit 1
  fi
fi
if ! grep -q 'docker-compose.override.yml' "${SETUP_DBAAS}"; then
  echo "regression: setup-dbaas.sh must apply docker-compose.override.yml when starting Compose" >&2
  exit 1
fi
if ! grep -q 'dbaas_die "missing .*docker-compose.override.yml' "${SETUP_DBAAS}"; then
  echo "regression: setup-dbaas.sh must hard-fail (dbaas_die) when override.yml is missing" >&2
  exit 1
fi
if ! grep -qE "grep -qE '\\^  db:'" "${ONBOOT}"; then
  echo "regression: 001_onboot must gate post-DBaaS-failure Compose on local db still present" >&2
  exit 1
fi
# Kong unreachable must fail hard on DBaaS too (no soft exit 0 skipping ALPN).
if grep -n 'wait_for_kong_http' -A20 "${ONBOOT}" | grep -q 'exit 0'; then
  echo "regression: 001_onboot must not soft-exit 0 when Kong is unreachable (ALPN must gate first boot)" >&2
  exit 1
fi
if ! grep -q 'assert_alpn_no_h2' "${SETUP_DBAAS}"; then
  echo "regression: setup-dbaas.sh must run ALPN checks after Managed DB compose up" >&2
  exit 1
fi
# v1.26.08+ has no analytics service; inventing a bare analytics: overlay breaks compose up.
PREPARE_LF=$(resolve_file "/var/lib/digitalocean/prepare-logflare-ssl.sh" "${SUPABASE_DIR}/files/var/lib/digitalocean/prepare-logflare-ssl.sh")
if ! grep -q 'HAS_ANALYTICS' "${SETUP_DBAAS}"; then
  echo "regression: setup-dbaas.sh must gate analytics/Logflare overlay with HAS_ANALYTICS" >&2
  exit 1
fi
if ! grep -q 'no analytics service' "${PREPARE_LF}"; then
  echo "regression: prepare-logflare-ssl.sh must no-op when analytics is absent from compose" >&2
  exit 1
fi
if ! grep -q 'sslmode=require' "${SETUP_DBAAS}" || ! grep -q 'POSTGRES_DB:.*sslmode' "${SETUP_DBAAS}"; then
  echo "regression: setup-dbaas.sh must set Studio POSTGRES_DB with sslmode=require for Managed PG" >&2
  exit 1
fi
if ! grep -q 'POSTGRES_USER_READ_WRITE: supabase_admin' "${SETUP_DBAAS}"; then
  echo "regression: setup-dbaas.sh must set Studio POSTGRES_USER_READ_WRITE=supabase_admin for Managed PG" >&2
  exit 1
fi
if ! grep -q 'POSTGRES_USER_READ_ONLY: supabase_admin' "${SETUP_DBAAS}"; then
  echo "regression: setup-dbaas.sh must set Studio POSTGRES_USER_READ_ONLY=supabase_admin for Managed PG" >&2
  exit 1
fi
if ! grep -q 'STUDIO_POSTGRES_PASSWORD_URI' "${SETUP_DBAAS}"; then
  echo "regression: setup-dbaas.sh must URI-encode Studio password via STUDIO_POSTGRES_PASSWORD_URI" >&2
  exit 1
fi
if ! grep -q 'PG_META_DB_USER: supabase_admin' "${SETUP_DBAAS}"; then
  echo "regression: setup-dbaas.sh must set meta PG_META_DB_USER=supabase_admin for Managed PG" >&2
  exit 1
fi
if ! grep -q 'PG_META_DB_SSL_MODE: require' "${SETUP_DBAAS}"; then
  echo "regression: setup-dbaas.sh must set meta PG_META_DB_SSL_MODE=require" >&2
  exit 1
fi
if ! grep -q 'up -d --force-recreate' "${SETUP_DBAAS}"; then
  echo "regression: setup-dbaas.sh must force-recreate Compose after rewriting POSTGRES_* env" >&2
  exit 1
fi
if [ ! -f "${PORTS_SRC}" ]; then
  echo "regression: missing packaged ports override source ${PORTS_SRC}" >&2
  exit 1
fi

if ! grep -q 'KONG_PROXY_LISTEN: ${KONG_PROXY_LISTEN}' "${COMPOSE_FILE}"; then
  echo "regression: docker-compose.yml must pass KONG_PROXY_LISTEN into the kong service" >&2
  exit 1
fi
if ! grep -q 'KONG_ADMIN_LISTEN: ${KONG_ADMIN_LISTEN}' "${COMPOSE_FILE}"; then
  echo "regression: docker-compose.yml must pass KONG_ADMIN_LISTEN into the kong service" >&2
  exit 1
fi

if kong_env_has_http2_listen "${ENV_FILE}"; then
  echo "regression: ${ENV_FILE} must not set KONG_*_LISTEN with http2" >&2
  exit 1
fi

if ! grep -q '^KONG_PROXY_LISTEN=0\.0\.0\.0:8000' "${ENV_FILE}"; then
  echo "regression: KONG_PROXY_LISTEN must be set without http2" >&2
  exit 1
fi

if nginx_site_listens_with_http2 "${SSL_TEMPLATE}"; then
  echo "regression: supabase_ssl template must not use listen … http2" >&2
  exit 1
fi

if nginx_site_listens_with_http2 "${NGX_SITE}"; then
  echo "regression: default nginx site must not use listen … http2 (pre-domain)" >&2
  exit 1
fi

# MP-9240: Kong is published on 127.0.0.1 only; nginx must not use "localhost"
# (often ::1) or Studio returns 502.
if ! grep -qE 'server[[:space:]]+127\.0\.0\.1:8000' "${NGX_SITE}"; then
  echo "regression: ${NGX_SITE} upstream must proxy to 127.0.0.1:8000 (not localhost)" >&2
  exit 1
fi
if grep -qE 'server[[:space:]]+localhost:8000' "${NGX_SITE}" "${SSL_TEMPLATE}"; then
  echo "regression: nginx upstream must not use localhost:8000 (IPv6 ::1 → 502 with MP-9240)" >&2
  exit 1
fi
if ! grep -qE 'server[[:space:]]+127\.0\.0\.1:8000' "${SSL_TEMPLATE}"; then
  echo "regression: ${SSL_TEMPLATE} upstream must proxy to 127.0.0.1:8000 (not localhost)" >&2
  exit 1
fi

if [ -f /etc/nginx/conf.d/default.conf ]; then
  echo "regression: /etc/nginx/conf.d/default.conf must be removed (nginx.org default)" >&2
  exit 1
fi
if [ -e /etc/nginx/sites-enabled/default ]; then
  echo "regression: /etc/nginx/sites-enabled/default must be removed (conflicts with supabase server_name _)" >&2
  exit 1
fi

if ! grep -q 'sites-enabled' /etc/nginx/nginx.conf; then
  echo "regression: /etc/nginx/nginx.conf must include sites-enabled" >&2
  exit 1
fi

if command -v nginx >/dev/null 2>&1; then
  ver=$(nginx -v 2>&1 | sed -n 's/.*nginx\/\([0-9.]*\).*/\1/p')
  major=$(echo "${ver}" | cut -d. -f1)
  minor=$(echo "${ver}" | cut -d. -f2)
  patch=$(echo "${ver}" | cut -d. -f3)
  if [ "${major}" -lt 1 ] || { [ "${major}" -eq 1 ] && [ "${minor}" -lt 31 ]; } || \
     { [ "${major}" -eq 1 ] && [ "${minor}" -eq 31 ] && [ "${patch}" -lt 9 ]; }; then
    echo "regression: host nginx ${ver} is below 1.31.9 (CVE-2026-123007)" >&2
    exit 1
  fi
  nginx_t_out="$(nginx -t 2>&1)" || {
    echo "regression: nginx -t failed on build host" >&2
    echo "${nginx_t_out}" >&2
    exit 1
  }
  if echo "${nginx_t_out}" | grep -qi 'conflicting server name'; then
    echo "regression: nginx reports conflicting server_name" >&2
    echo "${nginx_t_out}" >&2
    exit 1
  fi
else
  echo "regression: nginx binary missing on build host" >&2
  exit 1
fi

# Require loopback host IPs for Kong + Supavisor only (scoped; ignore other services).
verify_localhost_publishes() {
  local json
  cd "${COMPOSE_DIR}"
  echo "regression: verifying Kong/Supavisor publishes are loopback-only..."
  if ! command -v jq >/dev/null 2>&1; then
    echo "regression: jq required to validate compose port host_ip" >&2
    return 1
  fi
  if ! json=$(docker compose "${COMPOSE_ARGS[@]}" config --format json); then
    echo "regression: docker compose config failed with ${COMPOSE_ARGS[*]}" >&2
    return 1
  fi
  if ! jq -e '
    def ports_ok($svc; $targets):
      (.services[$svc].ports // []) as $p
      | ($p | length) >= ($targets | length)
      and all($p[]; ((.host_ip // "0.0.0.0") == "127.0.0.1"))
      and (($p | map(.target | tonumber) | unique | sort) == ($targets | sort));
    ports_ok("kong"; [8000, 8443])
    and ports_ok("supavisor"; [5432, 6543])
  ' <<<"${json}" >/dev/null; then
    echo "regression: Kong/Supavisor must publish only on host_ip 127.0.0.1 for 8000/8443/5432/6543" >&2
    jq -r '
      .services.kong.ports // [],
      .services.supavisor.ports // []
      | .[]
      | "\(.host_ip // "0.0.0.0"):\(.published // "")->\(.target)"
    ' <<<"${json}" >&2 || true
    return 1
  fi
}

verify_kong_listen_in_container() {
  local out
  cd "${COMPOSE_DIR}"
  echo "regression: verifying KONG_*_LISTEN reaches kong container..."
  if ! docker compose "${COMPOSE_ARGS[@]}" pull kong; then
    echo "regression: docker compose pull kong failed" >&2
    return 1
  fi
  out=$(docker compose "${COMPOSE_ARGS[@]}" run --rm --no-deps --entrypoint /bin/sh kong -c \
    'printf "PROXY=%s\nADMIN=%s\n" "$KONG_PROXY_LISTEN" "$KONG_ADMIN_LISTEN"')
  if ! grep -q '^PROXY=0\.0\.0\.0:8000' <<<"${out}"; then
    echo "regression: KONG_PROXY_LISTEN not injected into kong container (got: ${out})" >&2
    return 1
  fi
  if grep -qi 'http2' <<<"${out}"; then
    echo "regression: kong container listen env still contains http2" >&2
    return 1
  fi
}

verify_localhost_publishes
verify_kong_listen_in_container

if docker ps --format '{{.Names}}' | grep -qx supabase-kong; then
  https_port=$(sed -n 's/^KONG_HTTPS_PORT=//p' "${ENV_FILE}" | tail -n1)
  https_port="${https_port:-8443}"
  assert_alpn_no_h2 "Kong HTTPS" 127.0.0.1 "${https_port}"
else
  echo "regression: supabase-kong not running; compose env injection verified (ALPN checked on first boot)"
fi

echo "supabase-24-04 regression checks ok (${application_version}, CVE-2026-123007 + MP-9240 + MP-9247)"
