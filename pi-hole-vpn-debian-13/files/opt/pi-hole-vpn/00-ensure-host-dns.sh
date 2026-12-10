#!/bin/bash
# Keep the Droplet's own resolver working during first-boot installs.
# Unbound is only for Pi-hole (127.0.0.1#5335); it must NOT own /etc/resolv.conf.
#
# IMPORTANT: do not treat "dig @1.1.1.1" alone as success — that bypasses
# NSS /resolv.conf. Gravity/curl use getaddrinfo; if getent fails, blocklist
# downloads time out with "Resolving timed out".
#
# Common failure on Debian: dig @1.1.1.1 works but getent fails because
# libnss_resolve (systemd-resolved) answers NSS and never reads our
# /etc/resolv.conf nameservers.
set -euo pipefail

write_resolv_conf() {
  cat > /etc/resolv.conf <<'EOF'
# Managed by Pi-hole VPN 1-Click (host resolver; VPN clients use Unbound via Pi-hole)
nameserver 1.1.1.1
nameserver 8.8.8.8
nameserver 67.207.67.2
nameserver 67.207.67.3
# single-request: avoid A+AAAA parallel stalls when IPv6 DNS path is broken
options timeout:2 attempts:3 single-request
EOF
}

# Point systemd-resolved at public DNS and keep StubListener off so it does
# not fight our static resolv.conf / reclaim :53.
fix_systemd_resolved() {
  mkdir -p /etc/systemd/resolved.conf.d
  cat > /etc/systemd/resolved.conf.d/99-pihole-vpn-host-dns.conf <<'EOF'
[Resolve]
DNS=1.1.1.1 8.8.8.8
FallbackDNS=67.207.67.2 67.207.67.3
DNSStubListener=no
EOF
  if systemctl list-unit-files systemd-resolved.service >/dev/null 2>&1 \
     && systemctl is-active --quiet systemd-resolved 2>/dev/null; then
    timeout 20 systemctl restart systemd-resolved >/dev/null 2>&1 || true
  fi
}

# Last resort when getent fails: stop NSS from short-circuiting on broken
# resolve(8). Backup at /etc/nsswitch.conf.pihole-vpn-bak; restored on
# --unlock after finalize (steady state keeps resolved drop-in).
force_nsswitch_files_dns() {
  if [ ! -f /etc/nsswitch.conf ]; then
    return 0
  fi
  if ! grep -qE '^hosts:.*\bresolve\b' /etc/nsswitch.conf; then
    return 0
  fi
  if [ ! -f /etc/nsswitch.conf.pihole-vpn-bak ]; then
    cp /etc/nsswitch.conf /etc/nsswitch.conf.pihole-vpn-bak
  fi
  # Keep files first; use classic dns so /etc/resolv.conf is honored.
  sed -i -E 's/^hosts:.*/hosts: files dns/' /etc/nsswitch.conf
  echo "WARNING: nsswitch hosts set to 'files dns' (restored on host-dns --unlock)" >&2
}

restore_nsswitch_from_bak() {
  if [ -f /etc/nsswitch.conf.pihole-vpn-bak ]; then
    cp /etc/nsswitch.conf.pihole-vpn-bak /etc/nsswitch.conf
    echo "Restored /etc/nsswitch.conf from pihole-vpn backup after install lock."
  fi
}

system_resolver_ok() {
  # Prefer IPv4 A lookups — matches curl/apt; avoids AAAA timeout false negatives.
  timeout 5 getent ahostsv4 github.com >/dev/null 2>&1 \
    && timeout 5 getent ahostsv4 raw.githubusercontent.com >/dev/null 2>&1
}

ensure_host_dns() {
  local lock="${1:-}"

  # Best-effort: disable resolvconf hooks (never block on systemctl)
  timeout 10 systemctl disable --now unbound-resolvconf.service >/dev/null 2>&1 || true
  if [ -f /etc/resolvconf.conf ]; then
    sed -Ei 's/^unbound_conf=/#unbound_conf=/' /etc/resolvconf.conf || true
  fi
  rm -f /etc/unbound/unbound.conf.d/resolvconf_resolvers.conf

  # Drop symlink managers for a static file
  chattr -i /etc/resolv.conf 2>/dev/null || true
  if [ -L /etc/resolv.conf ]; then
    rm -f /etc/resolv.conf
  fi

  write_resolv_conf
  fix_systemd_resolved

  if [ "${lock}" = "--lock" ]; then
    # Non-fatal: some images lack chattr / immutable support
    timeout 5 chattr +i /etc/resolv.conf 2>/dev/null || true
  fi

  local i
  for i in 1 2 3 4 5; do
    if system_resolver_ok; then
      echo "Host DNS OK (github.com + raw.githubusercontent.com resolve via system resolver)."
      return 0
    fi
    sleep 2
  done

  # dig works + getent fails ⇒ almost always NSS/resolved, not the network.
  # Force nsswitch on any ensure path (incl. retry's unlocked call); --unlock
  # restores from .pihole-vpn-bak after a successful finalize.
  echo "WARNING: getent still failing; forcing nsswitch hosts: files dns and retrying..." >&2
  force_nsswitch_files_dns
  write_resolv_conf
  if [ "${lock}" = "--lock" ]; then
    timeout 5 chattr +i /etc/resolv.conf 2>/dev/null || true
  fi

  for i in 1 2 3 4 5; do
    if system_resolver_ok; then
      echo "Host DNS OK after nsswitch fix (github.com + raw.githubusercontent.com)."
      return 0
    fi
    sleep 2
  done

  echo "ERROR: system resolver cannot resolve github.com / raw.githubusercontent.com" >&2
  echo "ERROR: resolv.conf:" >&2
  cat /etc/resolv.conf >&2 || true
  echo "ERROR: nsswitch hosts:" >&2
  grep -E '^hosts:' /etc/nsswitch.conf >&2 || true
  echo "ERROR: systemd-resolved active=$(systemctl is-active systemd-resolved 2>/dev/null || echo n/a)" >&2
  echo "ERROR: getent ahostsv4 github.com:" >&2
  timeout 5 getent ahostsv4 github.com >&2 || true
  echo "ERROR: dig @1.1.1.1 (bypass check):" >&2
  dig +time=2 +tries=1 @1.1.1.1 github.com A >&2 || true
  return 1
}

unlock_host_dns() {
  timeout 5 chattr -i /etc/resolv.conf 2>/dev/null || true
  # Drop install-only nsswitch override; resolved drop-in remains for steady state.
  restore_nsswitch_from_bak
}

case "${1:-}" in
  --unlock) unlock_host_dns; ensure_host_dns ;;
  --lock) ensure_host_dns --lock ;;
  *) ensure_host_dns ;;
esac
