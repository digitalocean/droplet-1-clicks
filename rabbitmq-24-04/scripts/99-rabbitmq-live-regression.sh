#!/bin/bash
# Live-droplet regression for RabbitMQ 1-Click (MP-9242 / VULN-6173).
# Run: bash /tmp/99-rabbitmq-live-regression.sh
# Do NOT source this file (. script) — that can close an interactive SSH session.
# Safe ending: never bare-exit a login shell if accidentally sourced.

main() {
  set -uo pipefail

  local fail=0
  pass() { echo "PASS: $*"; }
  fail_() { echo "FAIL: $*" >&2; fail=$((fail + 1)); }

  local COOKIE_PATH=/var/lib/rabbitmq/.erlang.cookie
  local ROOT_COOKIE=/root/.erlang.cookie
  local PASS_FILE=/root/.digitalocean_password
  local mode owner cookie_len root_mode pmode users code guest_code plugin_enabled
  local admin_rabbitmq_pass=""

  echo "=== rabbitmq-24-04 live regression (MP-9242) ==="

  if systemctl is-enabled rabbitmq-server >/dev/null 2>&1; then
    pass "rabbitmq-server is enabled"
  else
    fail_ "rabbitmq-server is not enabled (still masked/disabled from image bake?)"
  fi

  if systemctl is-active --quiet rabbitmq-server; then
    pass "rabbitmq-server is active"
  else
    fail_ "rabbitmq-server is not active"
  fi

  if ! timeout 30 rabbitmqctl await_startup >/dev/null 2>&1; then
    fail_ "rabbitmqctl await_startup timed out"
  else
    pass "rabbitmqctl await_startup ok"
  fi

  if [ ! -f "$COOKIE_PATH" ]; then
    fail_ "missing $COOKIE_PATH (first boot should generate a per-droplet cookie)"
  else
    pass "cookie exists at $COOKIE_PATH"
    mode=$(stat -c '%a' "$COOKIE_PATH" 2>/dev/null || stat -f '%OLp' "$COOKIE_PATH")
    owner=$(stat -c '%U:%G' "$COOKIE_PATH" 2>/dev/null || stat -f '%Su:%Sg' "$COOKIE_PATH")
    if [ "$mode" = "400" ]; then
      pass "cookie mode is 400"
    else
      fail_ "cookie mode is $mode (expected 400)"
    fi
    if [ "$owner" = "rabbitmq:rabbitmq" ]; then
      pass "cookie owner is rabbitmq:rabbitmq"
    else
      fail_ "cookie owner is $owner (expected rabbitmq:rabbitmq)"
    fi
    cookie_len=$(wc -c < "$COOKIE_PATH" | tr -d ' ')
    if [ "$cookie_len" -ge 16 ]; then
      pass "cookie length ${cookie_len} (>= 16)"
    else
      fail_ "cookie length ${cookie_len} looks too short"
    fi
  fi

  if [ -f "$ROOT_COOKIE" ] && [ -f "$COOKIE_PATH" ]; then
    if cmp -s "$COOKIE_PATH" "$ROOT_COOKIE"; then
      pass "root cookie matches rabbitmq cookie"
    else
      fail_ "root cookie does not match rabbitmq cookie (rabbitmqctl as root will fail)"
    fi
    root_mode=$(stat -c '%a' "$ROOT_COOKIE" 2>/dev/null || stat -f '%OLp' "$ROOT_COOKIE")
    if [ "$root_mode" = "400" ]; then
      pass "root cookie mode is 400"
    else
      fail_ "root cookie mode is $root_mode (expected 400)"
    fi
  else
    pass "no separate root cookie (optional)"
  fi

  if [ ! -f "$PASS_FILE" ]; then
    fail_ "missing $PASS_FILE"
  else
    pass "password file exists"
    pmode=$(stat -c '%a' "$PASS_FILE" 2>/dev/null || stat -f '%OLp' "$PASS_FILE")
    if [ "$pmode" = "600" ]; then
      pass "password file mode is 600"
    else
      fail_ "password file mode is $pmode (expected 600)"
    fi
    # shellcheck disable=SC1090
    . "$PASS_FILE"
    if [ -n "${admin_rabbitmq_pass:-}" ]; then
      pass "admin_rabbitmq_pass is set in password file"
    else
      fail_ "admin_rabbitmq_pass missing/empty in $PASS_FILE"
    fi
  fi

  users=$(rabbitmqctl list_users -q 2>/dev/null || rabbitmqctl list_users)
  if echo "$users" | awk '{print $1}' | grep -qx guest; then
    fail_ "default guest user still exists (must be deleted)"
  else
    pass "guest user is absent"
  fi

  if echo "$users" | awk '{print $1}' | grep -qx admin; then
    pass "admin user exists"
  else
    fail_ "admin user missing (management UI would have no users after mnesia wipe)"
  fi

  if echo "$users" | grep -E '^admin[[:space:]]' | grep -qi administrator; then
    pass "admin has administrator tag"
  else
    fail_ "admin is missing administrator tag (got: $(echo "$users" | grep -E '^admin[[:space:]]' || true))"
  fi

  if [ -n "${admin_rabbitmq_pass:-}" ]; then
    if rabbitmqctl authenticate_user admin "${admin_rabbitmq_pass}" >/dev/null 2>&1; then
      pass "admin authenticates with password from $PASS_FILE"
    else
      fail_ "admin does not authenticate with password from $PASS_FILE"
    fi
  fi

  # RabbitMQ 4.x: `rabbitmq-plugins list -e` is unreliable; prefer enabled_plugins / [E*] / port.
  plugin_enabled=0
  if [ -f /etc/rabbitmq/enabled_plugins ] && grep -q 'rabbitmq_management' /etc/rabbitmq/enabled_plugins; then
    plugin_enabled=1
  elif rabbitmq-plugins list 2>/dev/null | grep -E '\[[Ee]\*?\].*rabbitmq_management' >/dev/null; then
    plugin_enabled=1
  elif ss -lnt 2>/dev/null | grep -qE '[:.]15672[[:space:]]'; then
    plugin_enabled=1
  fi
  if [ "$plugin_enabled" -eq 1 ]; then
    pass "rabbitmq_management plugin enabled"
  else
    fail_ "rabbitmq_management plugin not enabled"
  fi

  if ss -lnt | grep -qE '[:.]5672[[:space:]]'; then
    pass "AMQP listening on 5672"
  else
    fail_ "nothing listening on 5672"
  fi

  if ss -lnt | grep -qE '[:.]15672[[:space:]]'; then
    pass "management UI listening on 15672"
  else
    fail_ "nothing listening on 15672"
  fi

  if [ -n "${admin_rabbitmq_pass:-}" ]; then
    code=$(curl -s -o /dev/null -w '%{http_code}' -u "admin:${admin_rabbitmq_pass}" http://127.0.0.1:15672/api/whoami || true)
    if [ "$code" = "200" ]; then
      pass "management API /api/whoami returns 200 for admin"
    else
      fail_ "management API /api/whoami returned HTTP ${code:-none} for admin"
    fi
    guest_code=$(curl -s -o /dev/null -w '%{http_code}' -u 'guest:guest' http://127.0.0.1:15672/api/whoami || true)
    if [ "$guest_code" = "401" ] || [ "$guest_code" = "403" ]; then
      pass "guest:guest rejected by management API (HTTP ${guest_code})"
    else
      fail_ "guest:guest not rejected (HTTP ${guest_code:-none}; expected 401/403)"
    fi
  fi

  if command -v ufw >/dev/null 2>&1 && ufw status 2>/dev/null | grep -qi 'Status: active'; then
    if ufw status | grep -qE '\b5672\b'; then
      pass "ufw allows 5672"
    else
      fail_ "ufw active but 5672 not listed"
    fi
    if ufw status | grep -qE '\b15672\b'; then
      pass "ufw allows 15672"
    else
      fail_ "ufw active but 15672 not listed"
    fi
  fi

  echo "=== summary ==="
  if [ "$fail" -eq 0 ]; then
    echo "rabbitmq-24-04 live regression: ALL CHECKS PASSED"
    return 0
  fi
  echo "rabbitmq-24-04 live regression: ${fail} CHECK(S) FAILED" >&2
  return 1
}

main
status=$?
# Only exit the process when executed as a script — not when sourced into SSH.
if [ "${BASH_SOURCE[0]}" = "$0" ]; then
  exit "$status"
fi
return "$status"
