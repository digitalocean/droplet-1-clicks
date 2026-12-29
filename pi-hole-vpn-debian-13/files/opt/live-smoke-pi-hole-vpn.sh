#!/bin/bash
# Live Droplet smoke test for Pi-hole VPN 1-Click (shipped on the image).
# Run as root after first-boot completes:
#   /opt/live-smoke-pi-hole-vpn.sh
#
# Repo mirror (same checks): pi-hole-vpn-debian-13/scripts/live-smoke-test.sh
set -euo pipefail
export PATH="/usr/local/sbin:/usr/local/bin:/usr/sbin:/usr/bin:/sbin:/bin"

PASS=0
FAIL=0
WARN=0

ok()   { echo "  PASS  $*"; PASS=$((PASS + 1)); }
bad()  { echo "  FAIL  $*"; FAIL=$((FAIL + 1)); }
warn() { echo "  WARN  $*"; WARN=$((WARN + 1)); }

echo "=== Pi-hole VPN live smoke test $(date -u +%Y-%m-%dT%H:%M:%SZ) ==="
echo

echo "-- 1. First-boot status"
STATUS_FILE=/var/lib/digitalocean/pi-hole-vpn-setup-status
MARKER=/var/lib/digitalocean/pi-hole-vpn-initialized
if [ -f "${STATUS_FILE}" ]; then
  st="$(tr -d '\n' < "${STATUS_FILE}")"
  echo "  status: ${st}"
  case "${st}" in
    complete) ok "setup status is complete" ;;
    FAILED*) bad "setup status FAILED — run /opt/retry-pi-hole-vpn-setup.sh" ;;
    *) warn "setup still in progress: ${st}" ;;
  esac
else
  bad "missing ${STATUS_FILE}"
fi
if [ -f "${MARKER}" ]; then
  ok "initialized marker present ($(cat "${MARKER}"))"
else
  bad "missing ${MARKER}"
fi
echo

echo "-- 2. Services"
# Base unit must be loadable — drop-in alone yields "could not be found".
if systemctl cat pihole-FTL >/dev/null 2>&1; then
  ok "pihole-FTL.service unit present"
else
  bad "pihole-FTL.service unit missing"
fi
for unit in wg-quick@wg0 unbound pihole-FTL; do
  if systemctl is-active --quiet "${unit}"; then
    ok "${unit} is active"
  else
    bad "${unit} is $(systemctl is-active "${unit}" 2>/dev/null || echo missing)"
  fi
done
if systemctl is-enabled --quiet wg-quick@wg0.service 2>/dev/null \
   || [ -e /etc/systemd/system/multi-user.target.wants/wg-quick@wg0.service ]; then
  ok "wg-quick@wg0 enabled for boot"
else
  bad "wg-quick@wg0 not enabled for boot"
fi
DROPIN=/etc/systemd/system/pihole-FTL.service.d/10-after-wireguard.conf
if [ -f "${DROPIN}" ]; then
  ok "FTL WireGuard drop-in present"
  if grep -q 'ExecStartPre=+/opt/pi-hole-vpn/ensure-wireguard.sh --prestart' "${DROPIN}"; then
    ok "FTL ExecStartPre uses + (root) for ensure-wireguard"
  else
    bad "FTL ExecStartPre missing + prefix (User=pihole cannot read /etc/wireguard)"
  fi
else
  bad "missing pihole-FTL after-wireguard drop-in"
fi
echo

echo "-- 3. Built-in health assert"
if [ -x /opt/pi-hole-vpn/assert-stack-healthy.sh ]; then
  if /opt/pi-hole-vpn/assert-stack-healthy.sh; then
    ok "assert-stack-healthy.sh"
  else
    bad "assert-stack-healthy.sh"
  fi
else
  bad "missing /opt/pi-hole-vpn/assert-stack-healthy.sh"
fi
echo

echo "-- 4. WireGuard / DNS"
if [ -f /etc/wireguard/wg0.conf ]; then
  ok "wg0.conf exists"
else
  bad "missing /etc/wireguard/wg0.conf"
fi
if ip link show wg0 >/dev/null 2>&1; then
  ok "wg0 interface is up"
else
  bad "wg0 interface missing"
fi
if timeout 8 dig +time=3 +tries=2 @127.0.0.1 -p 5335 example.com A >/dev/null 2>&1; then
  ok "Unbound answers on 127.0.0.1#5335"
else
  bad "Unbound not answering on 127.0.0.1#5335"
fi
if timeout 5 dig +time=2 +tries=1 @10.2.53.1 pi.hole A >/dev/null 2>&1; then
  ok "Pi-hole answers pi.hole on 10.2.53.1"
else
  warn "Pi-hole dig @10.2.53.1 pi.hole failed (FTL may still be warming up)"
fi
echo

echo "-- 5. application.info (Marketplace / future autoupdate)"
APPINFO=/var/lib/digitalocean/application.info
if [ -f "${APPINFO}" ]; then
  ok "application.info present"
  if grep -q '^application_version="' "${APPINFO}"; then
    ok "application_version set: $(grep '^application_version=' "${APPINFO}")"
  else
    bad "application.info missing application_version"
  fi
  if grep -q '^ftl_version="' "${APPINFO}"; then
    ok "ftl_version set"
  else
    bad "application.info missing ftl_version"
  fi
  if grep -q '^web_version="' "${APPINFO}"; then
    ok "web_version set"
  else
    bad "application.info missing web_version"
  fi
else
  bad "missing ${APPINFO}"
fi
echo

echo "-- 6. Credentials / MOTD"
if [ -s /root/.pihole_password ]; then
  ok "admin password file present"
else
  bad "missing /root/.pihole_password"
fi
if [ -f /var/lib/digitalocean/wireguard-motd.txt ]; then
  ok "wireguard-motd.txt present"
  if grep -q 'Pi-hole admin password:' /var/lib/digitalocean/wireguard-motd.txt; then
    ok "MOTD includes Pi-hole password"
  else
    warn "MOTD missing Pi-hole password line"
  fi
else
  bad "missing wireguard-motd.txt"
fi
echo

echo "-- 7. Update remotes (must be GitHub, not image cache)"
if [ -d /etc/.pihole/.git ]; then
  remotes="$(git -C /etc/.pihole remote -v 2>/dev/null || true)"
  if echo "${remotes}" | grep -q 'github.com/pi-hole/pi-hole'; then
    ok "pi-hole origin → GitHub"
  elif echo "${remotes}" | grep -q 'pihole-cache'; then
    bad "pi-hole origin still points at local cache"
  else
    warn "unexpected pi-hole remotes: ${remotes}"
  fi
else
  warn "/etc/.pihole is not a git repo"
fi
if [ -d /var/www/html/admin/.git ]; then
  wremotes="$(git -C /var/www/html/admin remote -v 2>/dev/null || true)"
  if echo "${wremotes}" | grep -q 'github.com/pi-hole/web'; then
    ok "web origin → GitHub"
  elif echo "${wremotes}" | grep -q 'pihole-cache'; then
    bad "web origin still points at local cache"
  else
    warn "unexpected web remotes"
  fi
fi
echo

echo "-- 8. Firewall posture (spot check)"
if iptables -S INPUT 2>/dev/null | grep -q 'dport 22'; then
  ok "iptables mentions SSH/22"
else
  warn "could not confirm SSH rule in iptables"
fi
if ss -ulnp 2>/dev/null | grep -q ':51820'; then
  ok "UDP 51820 listening (WireGuard)"
else
  bad "UDP 51820 not listening"
fi
echo

echo "=== Summary: PASS=${PASS} FAIL=${FAIL} WARN=${WARN} ==="
if [ "${FAIL}" -gt 0 ]; then
  echo "RESULT: NOT OK"
  exit 1
fi
echo "RESULT: OK"
exit 0
