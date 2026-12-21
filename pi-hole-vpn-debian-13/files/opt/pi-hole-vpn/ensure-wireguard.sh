#!/bin/bash
# Ensure wg-quick@wg0 is enabled for boot and currently active.
#
# Usage:
#   ensure-wireguard.sh           # full enable + start (helpers / onboot)
#   ensure-wireguard.sh --prestart  # ExecStartPre only: verify wg0 is up.
#                                   # Must be invoked with systemd "+" so it
#                                   # runs as root (FTL User=pihole cannot
#                                   # traverse /etc/wireguard mode 700).
#                                   # Do NOT systemctl start/restart WG here
#                                   # (deadlocks under FTL start).
set -euo pipefail
export PATH="/usr/local/sbin:/usr/local/bin:/usr/sbin:/usr/bin:/sbin:/bin"

WANTS_LINK=/etc/systemd/system/multi-user.target.wants/wg-quick@wg0.service

fix_wants_link() {
  mkdir -p /etc/systemd/system/multi-user.target.wants
  local unit_src=""
  for cand in /lib/systemd/system/wg-quick@.service \
              /usr/lib/systemd/system/wg-quick@.service; do
    if [ -f "${cand}" ]; then
      unit_src="${cand}"
      break
    fi
  done
  if [ -z "${unit_src}" ]; then
    echo "ERROR: wg-quick@.service unit file not found" >&2
    return 1
  fi
  ln -sfn "${unit_src}" "${WANTS_LINK}"
  if [ ! -e "${WANTS_LINK}" ]; then
    echo "ERROR: failed to create ${WANTS_LINK}" >&2
    return 1
  fi
}

if [ "${1:-}" = "--prestart" ]; then
  # Called from pihole-FTL ExecStartPre (+ prefix). Requires= already ordered
  # WG start. Only gate on the live interface — do not require reading
  # /etc/wireguard/wg0.conf here (root-only perms) or rewrite wants/ under
  # FTL's ProtectSystem sandbox.
  if ! ip link show wg0 >/dev/null 2>&1; then
    echo "ERROR: wg0 interface is not up (Requires=wg-quick@wg0 did not bring it up)" >&2
    exit 1
  fi
  exit 0
fi

if [ ! -f /etc/wireguard/wg0.conf ]; then
  echo "ERROR: missing /etc/wireguard/wg0.conf" >&2
  exit 1
fi

# Fast path: already up + boot link — avoid systemctl enable/is-enabled which
# can hang indefinitely on Debian when dbus/systemd-sysv-install wedges.
if ip link show wg0 >/dev/null 2>&1 \
   && timeout 10 systemctl is-active --quiet wg-quick@wg0 2>/dev/null \
   && { [ -e "${WANTS_LINK}" ] \
        || timeout 10 systemctl is-enabled --quiet wg-quick@wg0.service 2>/dev/null; }; then
  echo "WireGuard wg-quick@wg0 is active and enabled for boot."
  exit 0
fi

timeout 45 systemctl enable wg-quick@wg0.service >/dev/null 2>&1 || true
fix_wants_link
timeout 30 systemctl daemon-reload >/dev/null 2>&1 || true

if ! timeout 10 systemctl is-active --quiet wg-quick@wg0 2>/dev/null; then
  if ! timeout 30 systemctl restart wg-quick@wg0; then
    timeout 30 systemctl start wg-quick@wg0 || {
      echo "ERROR: could not start wg-quick@wg0" >&2
      systemctl --no-pager --full status wg-quick@wg0 >&2 || true
      exit 1
    }
  fi
fi

timeout 10 systemctl is-active --quiet wg-quick@wg0

if timeout 10 systemctl is-enabled --quiet wg-quick@wg0.service 2>/dev/null \
   || [ -e "${WANTS_LINK}" ]; then
  echo "WireGuard wg-quick@wg0 is active and enabled for boot."
else
  echo "ERROR: wg-quick@wg0 is not enabled for boot" >&2
  exit 1
fi
