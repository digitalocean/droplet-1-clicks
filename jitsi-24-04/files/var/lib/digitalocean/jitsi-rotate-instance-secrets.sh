#!/bin/bash
# Rotate Jitsi TURN + focus/jvb XMPP secrets and self-signed certs for one hostname.
# Used by first-boot (MP-9244) and domain setup migration. Does not edit denied-peer-ip.
set -euo pipefail

usage() {
  echo "Usage: $0 [--old-host OLD_HOSTNAME] [--skip-nginx-certs] HOSTNAME" >&2
  echo "  --skip-nginx-certs  do not regenerate nginx self-signed certs (e.g. after Let's Encrypt)." >&2
  echo "                      Prosody certs are always regenerated." >&2
  exit 2
}

OLD_HOST=""
SKIP_NGINX_CERTS=0
HOSTNAME=""

while [ "$#" -gt 0 ]; do
  case "$1" in
    --old-host)
      [ "$#" -ge 2 ] || usage
      OLD_HOST="$2"
      shift 2
      ;;
    --skip-nginx-certs)
      SKIP_NGINX_CERTS=1
      shift
      ;;
    -h|--help)
      usage
      ;;
    *)
      if [ -n "$HOSTNAME" ]; then
        usage
      fi
      HOSTNAME="$1"
      shift
      ;;
  esac
done

[ -n "$HOSTNAME" ] || usage

AUTH_HOST="auth.${HOSTNAME}"
TURN_CONF="/etc/turnserver.conf"
PROSODY_HOST_CONF="/etc/prosody/conf.avail/${HOSTNAME}.cfg.lua"
JICOFO_HOCON="/etc/jitsi/jicofo/jicofo.conf"
JICOFO_ENV="/etc/jitsi/jicofo/config"
JVB_HOCON="/etc/jitsi/videobridge/jvb.conf"
JVB_ENV="/etc/jitsi/videobridge/config"
JVB_SIP="/etc/jitsi/videobridge/sip-communicator.properties"

turn_secret=$(openssl rand -hex 16)
focus_password=$(openssl rand -hex 16)
jvb_password=$(openssl rand -hex 16)

require_file() {
  local file="$1"
  local label="$2"
  if [ ! -f "$file" ]; then
    echo "ERROR: missing ${label}: ${file}" >&2
    exit 1
  fi
}

set_kv_file() {
  local file="$1"
  local key="$2"
  local value="$3"
  require_file "$file" "$key file"
  if grep -q "^${key}=" "$file"; then
    sed -i "s|^${key}=.*|${key}=${value}|" "$file"
  else
    printf '%s=%s\n' "$key" "$value" >> "$file"
  fi
}

# Rewrite the first quoted/unquoted assignment for KEY. Exits non-zero if no match.
replace_assignment() {
  local file="$1"
  local key="$2"
  local value="$3"
  require_file "$file" "$key config"
  python3 - "$file" "$key" "$value" <<'PY'
import re
import sys

path, key, value = sys.argv[1], sys.argv[2], sys.argv[3]
with open(path, encoding="utf-8") as f:
    text = f.read()

patterns = [
    rf'(?m)^(\s*{re.escape(key)}\s*=\s*)"[^"]*"',
    rf"(?m)^(\s*{re.escape(key)}\s*=\s*)'[^']*'",
    rf'(?m)^(\s*{re.escape(key)}\s*:\s*)"[^"]*"',
    rf"(?m)^(\s*{re.escape(key)}\s*:\s*)'[^']*'",
    # Unquoted HOCON / properties forms
    rf'(?m)^(\s*{re.escape(key)}\s*=\s*)[^\s#;][^\n]*',
    rf'(?m)^(\s*{re.escape(key)}\s*:\s*)[^\s#;][^\n]*',
]

updated = text
matched = False
for pattern in patterns:
    updated, count = re.subn(pattern, rf'\1"{value}"', updated, count=1)
    if count:
        matched = True
        break

if not matched:
    sys.stderr.write(f"ERROR: could not find {key} in {path}\n")
    sys.exit(1)

with open(path, "w", encoding="utf-8") as f:
    f.write(updated)
PY
}

update_prosody_turn_secret() {
  local file="$1"
  local secret="$2"
  require_file "$file" "Prosody host config"
  python3 - "$file" "$secret" <<'PY'
import re
import sys

path, secret = sys.argv[1], sys.argv[2]
with open(path, encoding="utf-8") as f:
    text = f.read()

updated = text
matched = False
for key in ("external_service_secret", "turncredentials_secret"):
    for pattern, repl in (
        (rf'(?m)^(\s*{key}\s*=\s*)"[^"]*"\s*;?', rf'\1"{secret}";'),
        (rf"(?m)^(\s*{key}\s*=\s*)'[^']*'\s*;?", rf"\1'{secret}';"),
        (rf'(?m)^(\s*{key}\s*=\s*)[^\s"\';#][^\n]*', rf'\1"{secret}";'),
    ):
        updated, count = re.subn(pattern, repl, updated, count=1)
        if count:
            matched = True
            break
    if matched:
        break

if not matched:
    sys.stderr.write(
        f"ERROR: could not update Prosody TURN secret "
        f"(external_service_secret/turncredentials_secret) in {path}\n"
    )
    sys.exit(1)

with open(path, "w", encoding="utf-8") as f:
    f.write(updated)
PY
}

update_turnserver_secret() {
  local secret="$1"
  require_file "$TURN_CONF" "coturn config"
  if grep -q '^static-auth-secret=' "$TURN_CONF"; then
    sed -i "s|^static-auth-secret=.*|static-auth-secret=${secret}|" "$TURN_CONF"
  elif grep -q '^static-auth-secret =' "$TURN_CONF"; then
    sed -i "s|^static-auth-secret =.*|static-auth-secret=${secret}|" "$TURN_CONF"
  else
    echo "ERROR: static-auth-secret not found in ${TURN_CONF}" >&2
    exit 1
  fi
}

update_jicofo_password() {
  local password="$1"
  local updated=0
  if [ -f "$JICOFO_HOCON" ]; then
    if command -v hocon >/dev/null 2>&1 && \
       hocon -f "$JICOFO_HOCON" set jicofo.xmpp.client.password "\"${password}\"" >/dev/null 2>&1; then
      updated=1
    else
      replace_assignment "$JICOFO_HOCON" password "$password"
      updated=1
    fi
  fi
  if [ -f "$JICOFO_ENV" ]; then
    set_kv_file "$JICOFO_ENV" JICOFO_AUTH_PASSWORD "$password"
    updated=1
  fi
  if [ "$updated" -eq 0 ]; then
    echo "ERROR: no Jicofo config found (${JICOFO_HOCON} or ${JICOFO_ENV})" >&2
    exit 1
  fi
}

update_jvb_password() {
  local password="$1"
  local updated=0
  if [ -f "$JVB_HOCON" ]; then
    if command -v hocon >/dev/null 2>&1 && \
       hocon -f "$JVB_HOCON" set videobridge.apis.xmpp-client.configs.shard.PASSWORD "\"${password}\"" >/dev/null 2>&1; then
      updated=1
    else
      replace_assignment "$JVB_HOCON" PASSWORD "$password"
      updated=1
    fi
  fi
  if [ -f "$JVB_ENV" ]; then
    set_kv_file "$JVB_ENV" JVB_SECRET "$password"
    updated=1
  fi
  if [ -f "$JVB_SIP" ] && grep -q '^org.jitsi.videobridge.xmpp.user.shard.PASSWORD=' "$JVB_SIP"; then
    sed -i "s|^org.jitsi.videobridge.xmpp.user.shard.PASSWORD=.*|org.jitsi.videobridge.xmpp.user.shard.PASSWORD=${password}|" "$JVB_SIP"
    updated=1
  fi
  if [ "$updated" -eq 0 ]; then
    echo "ERROR: no JVB config found (${JVB_HOCON}, ${JVB_ENV}, or sip-communicator.properties)" >&2
    exit 1
  fi
}

store_debconf_secrets() {
  echo "jicofo jicofo/jicofo-authpassword password ${focus_password}" | debconf-set-selections
  echo "jicofo jicofo/jicofo-authpassword seen true" | debconf-set-selections
  echo "jitsi-videobridge jitsi-videobridge/jvbsecret password ${jvb_password}" | debconf-set-selections
  echo "jitsi-videobridge jitsi-videobridge/jvbsecret seen true" | debconf-set-selections
  echo "jitsi-meet-prosody jitsi-meet-prosody/turn-secret password ${turn_secret}" | debconf-set-selections
  echo "jitsi-meet-prosody jitsi-meet-prosody/turn-secret seen true" | debconf-set-selections
}

unregister_account() {
  local user="$1"
  local host="$2"
  prosodyctl unregister "$user" "$host" >/dev/null 2>&1 || true
  # Older prosodyctl spelling
  prosodyctl deluser "${user}@${host}" >/dev/null 2>&1 || true
}

register_account() {
  local user="$1"
  local host="$2"
  local password="$3"
  unregister_account "$user" "$host"
  if ! prosodyctl register "$user" "$host" "$password" >/dev/null 2>&1; then
    printf '%s\n%s\n' "$password" "$password" | prosodyctl adduser "${user}@${host}" >/dev/null
  fi
}

regenerate_nginx_certs() {
  local cert="/etc/jitsi/meet/${HOSTNAME}.crt"
  local key="/etc/jitsi/meet/${HOSTNAME}.key"
  install -d -m 0755 /etc/jitsi/meet
  # Only replace local self-signed material; leave Let's Encrypt symlinks alone.
  if [ -L "$cert" ] || [ -L "$key" ]; then
    return 0
  fi
  openssl req -x509 -nodes -days 3650 -newkey rsa:2048 \
    -keyout "$key" \
    -out "$cert" \
    -subj "/CN=${HOSTNAME}" >/dev/null 2>&1
  chmod 0644 "$cert"
  chmod 0600 "$key"
}

regenerate_prosody_certs() {
  local name
  for name in "$HOSTNAME" "$AUTH_HOST"; do
    rm -f "/var/lib/prosody/${name}.crt" "/var/lib/prosody/${name}.key" \
      "/var/lib/prosody/${name}.cnf" \
      "/etc/prosody/certs/${name}.crt" "/etc/prosody/certs/${name}.key"
    echo | prosodyctl cert generate "$name" >/dev/null
    ln -sf "/var/lib/prosody/${name}.key" "/etc/prosody/certs/${name}.key"
    ln -sf "/var/lib/prosody/${name}.crt" "/etc/prosody/certs/${name}.crt"
  done
  ln -sf "/var/lib/prosody/${AUTH_HOST}.crt" "/usr/local/share/ca-certificates/${AUTH_HOST}.crt"
  update-ca-certificates -f >/dev/null 2>&1 || true
}

restart_service() {
  local svc="$1"
  if systemctl restart "${svc}.service" >/dev/null 2>&1; then
    return 0
  fi
  if service "$svc" restart >/dev/null 2>&1; then
    return 0
  fi
  echo "ERROR: failed to restart ${svc}" >&2
  exit 1
}

assert_active() {
  local svc="$1"
  local i
  for i in 1 2 3 4 5 6 7 8 9 10; do
    if systemctl is-active --quiet "${svc}.service" 2>/dev/null; then
      return 0
    fi
    # Non-systemd fallback
    if ! command -v systemctl >/dev/null 2>&1 && service "$svc" status >/dev/null 2>&1; then
      return 0
    fi
    sleep 1
  done
  echo "ERROR: ${svc} is not active after restart" >&2
  systemctl status "${svc}.service" --no-pager >&2 || true
  exit 1
}

restart_and_assert() {
  local svc="$1"
  restart_service "$svc"
  assert_active "$svc"
}

restart_jitsi_stack() {
  restart_and_assert prosody
  # Allow Prosody to finish loading VirtualHosts before dependent services connect.
  sleep 2
  if systemctl list-unit-files coturn.service 2>/dev/null | grep -q coturn.service; then
    restart_and_assert coturn
  else
    systemctl restart coturn.service >/dev/null 2>&1 || service coturn restart >/dev/null 2>&1 || true
  fi
  restart_and_assert jicofo
  restart_and_assert jitsi-videobridge2
  if command -v nginx >/dev/null 2>&1; then
    if nginx -t >/dev/null 2>&1; then
      systemctl restart nginx.service >/dev/null 2>&1 || service nginx restart >/dev/null 2>&1 || true
    fi
  fi
}

echo "Rotating Jitsi instance secrets for ${HOSTNAME}"

update_turnserver_secret "$turn_secret"
update_prosody_turn_secret "$PROSODY_HOST_CONF" "$turn_secret"
# conf.d may be a symlink to conf.avail; also patch any duplicate enabled copy.
if [ -f "/etc/prosody/conf.d/${HOSTNAME}.cfg.lua" ] && \
   [ ! "/etc/prosody/conf.d/${HOSTNAME}.cfg.lua" -ef "$PROSODY_HOST_CONF" ]; then
  update_prosody_turn_secret "/etc/prosody/conf.d/${HOSTNAME}.cfg.lua" "$turn_secret"
fi

update_jicofo_password "$focus_password"
update_jvb_password "$jvb_password"
store_debconf_secrets

# --skip-nginx-certs: leave nginx/LE material alone (domain setup). Always refresh Prosody certs.
if [ "$SKIP_NGINX_CERTS" -eq 0 ]; then
  regenerate_nginx_certs
fi
regenerate_prosody_certs

# Prosody must be up with the current VirtualHost before register.
restart_and_assert prosody
sleep 2

register_account focus "$AUTH_HOST" "$focus_password"
register_account jvb "$AUTH_HOST" "$jvb_password"
prosodyctl mod_roster_command subscribe "focus.${HOSTNAME}" "focus@${AUTH_HOST}" >/dev/null 2>&1 || true

if [ -n "$OLD_HOST" ] && [ "$OLD_HOST" != "$HOSTNAME" ]; then
  unregister_account focus "auth.${OLD_HOST}"
  unregister_account jvb "auth.${OLD_HOST}"
fi

restart_jitsi_stack

echo "Jitsi instance secrets rotated for ${HOSTNAME}"
