#!/bin/bash
# Packer build-time checks for RabbitMQ 1-Click (MP-9242 / VULN-6173).
# Ensures cookie wipe + mask wiring cannot drift after 900-cleanup.
set -euo pipefail

: "${application_version:?application_version must be set}"

SCRIPT_DIR=$(cd "$(dirname "$0")" && pwd)
RABBITMQ_DIR=$(cd "${SCRIPT_DIR}/.." && pwd)

DEFAULT_ONBOOT="/var/lib/cloud/scripts/per-instance/001_onboot"
DEFAULT_MOTD="/etc/update-motd.d/99-one-click"
DEFAULT_INSTALL="${SCRIPT_DIR}/011-rabbitmq.sh"
DEFAULT_WIPE="${SCRIPT_DIR}/999-rabbitmq-cookie-wipe.sh"
DEFAULT_TEMPLATE="${RABBITMQ_DIR}/template.json"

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

ONBOOT=$(resolve_file "$DEFAULT_ONBOOT" "${RABBITMQ_DIR}/files/var/lib/cloud/scripts/per-instance/001_onboot")
MOTD=$(resolve_file "$DEFAULT_MOTD" "${RABBITMQ_DIR}/files/etc/update-motd.d/99-one-click")
INSTALL=$(resolve_file "$DEFAULT_INSTALL" "${RABBITMQ_DIR}/scripts/011-rabbitmq.sh")
WIPE=$(resolve_file "$DEFAULT_WIPE" "${RABBITMQ_DIR}/scripts/999-rabbitmq-cookie-wipe.sh")
TEMPLATE=$(resolve_file "$DEFAULT_TEMPLATE" "${RABBITMQ_DIR}/template.json")

if ! bash -n "$ONBOOT"; then
  echo "regression: bash -n failed for $ONBOOT" >&2
  exit 1
fi
if ! bash -n "$INSTALL"; then
  echo "regression: bash -n failed for $INSTALL" >&2
  exit 1
fi
if ! bash -n "$WIPE"; then
  echo "regression: bash -n failed for $WIPE" >&2
  exit 1
fi
if ! sh -n "$MOTD"; then
  echo "regression: sh -n failed for $MOTD" >&2
  exit 1
fi

# Install script must stop/disable/mask and wipe cookie before cleanup can restart it.
for needle in \
  'systemctl stop rabbitmq-server' \
  'systemctl disable rabbitmq-server' \
  'systemctl mask rabbitmq-server' \
  'rm -f /var/lib/rabbitmq/.erlang.cookie' \
  'rm -rf /var/lib/rabbitmq/mnesia/*'
do
  if ! grep -Fq "$needle" "$INSTALL"; then
    echo "regression: 011-rabbitmq.sh must contain: $needle" >&2
    exit 1
  fi
done

# Final wipe after apt cleanup must re-assert mask + wipe cookie/mnesia.
for needle in \
  'systemctl mask rabbitmq-server' \
  'rm -f /var/lib/rabbitmq/.erlang.cookie' \
  'rm -rf /var/lib/rabbitmq/mnesia/*'
do
  if ! grep -Fq "$needle" "$WIPE"; then
    echo "regression: 999-rabbitmq-cookie-wipe.sh must contain: $needle" >&2
    exit 1
  fi
done

if ! grep -Fq '999-rabbitmq-cookie-wipe.sh' "$TEMPLATE"; then
  echo "regression: template.json must run 999-rabbitmq-cookie-wipe.sh after 900-cleanup" >&2
  exit 1
fi

# Packer script order: cleanup before final cookie wipe.
cleanup_line=$(grep -n '900-cleanup\.sh' "$TEMPLATE" | head -n1 | cut -d: -f1 || true)
wipe_line=$(grep -n '999-rabbitmq-cookie-wipe\.sh' "$TEMPLATE" | head -n1 | cut -d: -f1 || true)
if [ -z "${cleanup_line}" ] || [ -z "${wipe_line}" ]; then
  echo "regression: could not locate cleanup/wipe script order in template.json" >&2
  exit 1
fi
if [ "${cleanup_line}" -ge "${wipe_line}" ]; then
  echo "regression: 999-rabbitmq-cookie-wipe.sh must run after 900-cleanup.sh" >&2
  exit 1
fi

# First boot must unmask/enable before start, create admin, delete guest.
for needle in \
  'systemctl unmask rabbitmq-server' \
  'systemctl enable rabbitmq-server' \
  'systemctl start rabbitmq-server' \
  'admin_rabbitmq_pass' \
  "add_user 'admin'" \
  'delete_user guest'
do
  if ! grep -Fq "$needle" "$ONBOOT"; then
    echo "regression: 001_onboot must contain: $needle" >&2
    exit 1
  fi
done

# Snapshot must not contain a baked Erlang cookie after the final wipe.
if [ -f /var/lib/rabbitmq/.erlang.cookie ] || [ -f /root/.erlang.cookie ]; then
  echo "regression: Erlang cookie still present after bake-time wipe (shared-cookie risk)" >&2
  exit 1
fi

if [ -d /var/lib/rabbitmq/mnesia ] && [ -n "$(ls -A /var/lib/rabbitmq/mnesia 2>/dev/null || true)" ]; then
  echo "regression: mnesia database still present after bake-time wipe" >&2
  exit 1
fi

# Service should still be masked in the snapshot (unmasked only on first boot).
if command -v systemctl >/dev/null 2>&1 && systemctl cat rabbitmq-server >/dev/null 2>&1; then
  state=$(systemctl is-enabled rabbitmq-server 2>/dev/null || true)
  if [ "$state" != "masked" ]; then
    echo "regression: rabbitmq-server is-enabled=$state (expected masked in snapshot)" >&2
    exit 1
  fi
fi

# Management plugin enablement must survive the cookie/mnesia wipe.
if [ -f /etc/rabbitmq/enabled_plugins ]; then
  if ! grep -q 'rabbitmq_management' /etc/rabbitmq/enabled_plugins; then
    echo "regression: /etc/rabbitmq/enabled_plugins must list rabbitmq_management" >&2
    exit 1
  fi
fi

echo "rabbitmq-24-04 regression checks ok (image ${application_version}, MP-9242 cookie wipe)"
