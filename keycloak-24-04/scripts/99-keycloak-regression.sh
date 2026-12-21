#!/bin/bash
# Lightweight checks during image build (Packer). Fails fast if wiring drifts.
# Comment lines and end-of-line # comments are ignored for textual safety checks.
set -euo pipefail

: "${application_version:?application_version must be set}"

SCRIPT_DIR=$(cd "$(dirname "$0")" && pwd)
KEYCLOAK_DIR=$(cd "$SCRIPT_DIR/.." && pwd)

# Packer guest paths; fall back to repo layout for local/CI without /var digitalocean tree.
DEFAULT_DOCKERFILE="/var/digitalocean/Dockerfile"
DEFAULT_ONBOOT="/var/lib/cloud/scripts/per-instance/001_onboot"
DEFAULT_MOTD="/etc/update-motd.d/99-one-click"
DEFAULT_NGX="/etc/nginx/sites-available/keycloak"

resolve_file() {
  local primary=$1
  local alt=$2
  if [ -f "$primary" ]; then
    printf '%s' "$primary"
  elif [ -n "$alt" ] && [ -f "$alt" ]; then
    printf '%s' "$alt"
  else
    echo "regression: missing file (expected $primary or $alt)" >&2
    exit 1
  fi
}

DOCKERFILE=$(resolve_file "$DEFAULT_DOCKERFILE" "$KEYCLOAK_DIR/files/var/digitalocean/Dockerfile")
ONBOOT=$(resolve_file "$DEFAULT_ONBOOT" "$KEYCLOAK_DIR/files/var/lib/cloud/scripts/per-instance/001_onboot")
MOTD=$(resolve_file "$DEFAULT_MOTD" "$KEYCLOAK_DIR/files/etc/update-motd.d/99-one-click")
NGX=$(resolve_file "$DEFAULT_NGX" "$KEYCLOAK_DIR/files/etc/nginx/sites-available/keycloak")
# Packer uploads scripts to a temp dir (sibling 020-ufw.sh may be absent).
# Prefer source checks when the repo/script layout is present; else live UFW state.
UFW_SCRIPT=""
if [ -f "$KEYCLOAK_DIR/scripts/020-ufw.sh" ]; then
  UFW_SCRIPT="$KEYCLOAK_DIR/scripts/020-ufw.sh"
elif [ -f "$KEYCLOAK_DIR/template.json" ]; then
  # Repo layout without the UFW script means the Packer script list would break.
  echo "regression: missing $KEYCLOAK_DIR/scripts/020-ufw.sh (required by template.json)" >&2
  exit 1
fi
LISTING=""
if [ -f "$KEYCLOAK_DIR/listing.md" ]; then
  LISTING="$KEYCLOAK_DIR/listing.md"
fi

# Remove bash/sh comments (# to EOL) for semantic greps only.
strip_shell_comments() {
  awk '{ sub(/#.*/, ""); print }' "$1"
}

# Unsafe: docker -e KC_PROXY_HEADERS=... (real env injection). Safe: same text only in comments.
onboot_sets_kc_proxy_headers() {
  strip_shell_comments "$1" | grep -qE '(^|[[:space:]])-e[[:space:]]+KC_PROXY_HEADERS='
}

onboot_full_exec_to_setup_log() {
  strip_shell_comments "$1" | grep -qE '^[[:space:]]*exec[[:space:]].*one_click_setup\.log'
}

run_regression_checks() {
  local df_resolved
  df_resolved=$DOCKERFILE
  if grep -q KEYCLOAK_VERSION_PLACEHOLDER "$DOCKERFILE"; then
    df_resolved=$(mktemp)
    trap 'rm -f "${df_resolved:-}" 2>/dev/null || true' EXIT
    sed "s|KEYCLOAK_VERSION_PLACEHOLDER|${application_version}|g" "$DOCKERFILE" >"$df_resolved"
  fi

  if ! grep -q "quay.io/keycloak/keycloak:${application_version}" "$df_resolved"; then
    echo "regression: Dockerfile must pin Keycloak image to ${application_version}" >&2
    return 1
  fi

  if grep -q "KEYCLOAK_VERSION_PLACEHOLDER" "$df_resolved"; then
    echo "regression: Dockerfile still contains KEYCLOAK_VERSION_PLACEHOLDER after substitute" >&2
    return 1
  fi

  if [ -f /etc/nginx/nginx.conf ]; then
    if ! nginx -t >/dev/null 2>&1; then
      echo "regression: nginx -t failed" >&2
      nginx -t
      return 1
    fi
  else
    echo "regression: skipping nginx -t (no /etc/nginx/nginx.conf — not a full image env)"
  fi

  if ! bash -n "$ONBOOT"; then
    echo "regression: bash -n failed for $ONBOOT" >&2
    return 1
  fi
  if ! sh -n "$MOTD"; then
    echo "regression: sh -n failed for $MOTD" >&2
    return 1
  fi

  if ! grep -q 'return 302 https://$host:8443$request_uri' "$NGX"; then
    echo "regression: nginx :80 must redirect to https://\$host:8443 (TLS for admin traffic)" >&2
    return 1
  fi
  if ! grep -q 'location ~ /.well-known' "$NGX"; then
    echo "regression: nginx must expose /.well-known for certbot" >&2
    return 1
  fi
  if grep -qE 'listen[[:space:]]+9001|https://\$host:9000' "$NGX"; then
    echo "regression: nginx must not expose/redirect management port 9000/9001" >&2
    return 1
  fi

  if strip_shell_comments "$ONBOOT" | grep -qE 'ufw allow[[:space:]]+9000'; then
    echo "regression: onboot must not publicly allow management port 9000" >&2
    return 1
  fi
  if ! grep -qE 'KC_HTTP_MANAGEMENT_HOST=127\.0\.0\.1' "$ONBOOT"; then
    echo "regression: onboot must bind Keycloak management to 127.0.0.1" >&2
    return 1
  fi
  if ! grep -qi 'DOCKER-USER' "$MOTD"; then
    echo "regression: MOTD must document DOCKER-USER filtering for Docker publishes" >&2
    return 1
  fi
  if [ -n "$LISTING" ]; then
    if ! grep -qi 'DOCKER-USER' "$LISTING"; then
      echo "regression: listing.md must document DOCKER-USER filtering" >&2
      return 1
    fi
    if grep -qiE 'allows? only.*(8443 and 9000|9000 and 8443)|Keycloak \(ports 8443 and 9000\)' "$LISTING"; then
      echo "regression: listing.md must not advertise public UFW allow for management port 9000" >&2
      return 1
    fi
    if ! grep -qE '8443' "$LISTING"; then
      echo "regression: listing.md must document Keycloak HTTPS port 8443" >&2
      return 1
    fi
    if ! grep -qE "Keycloak[[:space:]]*\\|[[:space:]]*${application_version}" "$LISTING"; then
      echo "regression: listing.md Software Included must list Keycloak ${application_version}" >&2
      return 1
    fi
  fi

  # MP-9247: DOCKER-USER installed + only intended public Keycloak port (8443).
  if [ -n "$UFW_SCRIPT" ]; then
    if ! sh -n "$UFW_SCRIPT"; then
      echo "regression: sh -n failed for $UFW_SCRIPT" >&2
      return 1
    fi
    if ! grep -q 'install-ufw-docker-user.sh' "$UFW_SCRIPT"; then
      echo "regression: 020-ufw.sh must install DOCKER-USER via install-ufw-docker-user.sh" >&2
      return 1
    fi
    if ! grep -q 'ufw allow 8443/tcp' "$UFW_SCRIPT"; then
      echo "regression: 020-ufw.sh must allow Keycloak HTTPS 8443" >&2
      return 1
    fi
    if strip_shell_comments "$UFW_SCRIPT" | grep -qE 'ufw allow[[:space:]]+9000'; then
      echo "regression: 020-ufw.sh must not publicly allow management port 9000" >&2
      return 1
    fi
  elif [ -f /etc/ufw/after.rules ]; then
    if ! grep -q '^:DOCKER-USER' /etc/ufw/after.rules && ! grep -q 'DOCKER-USER' /etc/ufw/after.rules; then
      echo "regression: /etc/ufw/after.rules missing DOCKER-USER (020-ufw.sh must run first)" >&2
      return 1
    fi
    if command -v ufw >/dev/null 2>&1; then
      ufw_status=$(ufw status || true)
      if ! printf '%s\n' "$ufw_status" | grep -qE '(^| )8443(/tcp)?([[:space:]]|$)'; then
        echo "regression: ufw status must allow 8443" >&2
        return 1
      fi
      if printf '%s\n' "$ufw_status" | grep -qE '(^| )9000(/tcp)?([[:space:]]|$)'; then
        echo "regression: ufw status must not allow management port 9000" >&2
        return 1
      fi
    fi
  else
    echo "regression: neither 020-ufw.sh source nor /etc/ufw/after.rules available for DOCKER-USER checks" >&2
    return 1
  fi

  if onboot_sets_kc_proxy_headers "$ONBOOT"; then
    echo "regression: onboot must not pass -e KC_PROXY_HEADERS=... (direct :8443 exposed; comments are ok)" >&2
    return 1
  fi
  if onboot_full_exec_to_setup_log "$ONBOOT"; then
    echo "regression: onboot must not redirect all output to setup log (sensitive traces)" >&2
    return 1
  fi
  if ! grep -q 'umask 077' "$ONBOOT"; then
    echo "regression: onboot must set umask 077 before writing secrets" >&2
    return 1
  fi
  if ! grep -q 'install -m 600' "$ONBOOT" || ! grep -q '/var/log/one_click_setup.log' "$ONBOOT"; then
    echo "regression: onboot must create /var/log/one_click_setup.log as 600 via install" >&2
    return 1
  fi
  if strip_shell_comments "$ONBOOT" | grep -qE 'chmod[[:space:]]+(600|400)[[:space:]]+/root/\.digitalocean_passwords'; then
    echo "regression: passwords file must rely on umask (no post-hoc chmod that implies a bad default mode)" >&2
    return 1
  fi

  # Behavioral check: under umask 077, a new root-owned file is 600 and inaccessible to group/other.
  local tmpfile
  tmpfile=$(mktemp /tmp/keycloak-regression-umask.XXXXXX)
  rm -f "$tmpfile"
  umask 077
  echo test >"$tmpfile"
  local perm
  if perm=$(stat -c '%a' "$tmpfile" 2>/dev/null); then
    :
  elif perm=$(stat -f '%OLp' "$tmpfile" 2>/dev/null); then
    :
  else
    echo "regression: unable to read mode bits for umask check" >&2
    rm -f "$tmpfile"
    return 1
  fi
  rm -f "$tmpfile"
  if [ "$perm" != "600" ]; then
    echo "regression: expected umask 077 to yield 600 file, got ${perm}" >&2
    return 1
  fi

  echo "keycloak-24-04 regression checks ok (image ${application_version})"
  return 0
}

run_selftest() {
  local failures=0
  local tdir d good bad

  tdir=$(mktemp -d)
  trap 'rm -rf "$tdir"' RETURN

  # Fixture: comment mentions KC_PROXY_HEADERS but no -e assignment — must PASS
  good="$tdir/onboot-good.sh"
  cat >"$good" <<'GOOD'
#!/bin/bash
umask 077
install -m 600 -o root -g root /dev/null /var/log/one_click_setup.log
# Do not set KC_PROXY_HEADERS: port 8443 exposed
docker run -d \
  -e KEYCLOAK_ADMIN=admin \
  image
GOOD

  # Fixture: real docker env — must FAIL detection when we expect unsafe
  bad="$tdir/onboot-bad.sh"
  cat >"$bad" <<'BAD'
#!/bin/bash
docker run \
  -e KC_PROXY_HEADERS=xforwarded \
  image
BAD

  if onboot_sets_kc_proxy_headers "$good"; then
    echo "selftest FAIL: good fixture (comment only) flagged as KC_PROXY_HEADERS set" >&2
    failures=$((failures + 1))
  else
    echo "selftest OK: comment-only KC_PROXY_HEADERS not treated as assignment"
  fi

  if ! onboot_sets_kc_proxy_headers "$bad"; then
    echo "selftest FAIL: bad fixture (-e KC_PROXY_HEADERS=) not detected" >&2
    failures=$((failures + 1))
  else
    echo "selftest OK: -e KC_PROXY_HEADERS= detected"
  fi

  # exec: comment must not false-positive
  d="$tdir/exec-pass.sh"
  printf '%s\n' '# exec >>/var/log/one_click_setup.log 2>&1' 'echo ok' >"$d"
  if onboot_full_exec_to_setup_log "$d"; then
    echo "selftest FAIL: commented exec should not match" >&2
    failures=$((failures + 1))
  else
    echo "selftest OK: commented exec line ignored"
  fi

  d="$tdir/exec-fail.sh"
  printf '%s\n' 'exec >>/var/log/one_click_setup.log 2>&1' >"$d"
  if ! onboot_full_exec_to_setup_log "$d"; then
    echo "selftest FAIL: real exec redirect should match" >&2
    failures=$((failures + 1))
  else
    echo "selftest OK: real exec redirect detected"
  fi

  if [ "$failures" -ne 0 ]; then
    echo "selftest: $failures failure(s)" >&2
    return 1
  fi
  echo "keycloak-24-04 regression selftest: all cases passed"
  return 0
}

if [ "${KEYCLOAK_REGRESSION_SELFTEST:-}" = 1 ]; then
  run_selftest
  exit $?
fi

run_regression_checks
exit $?
