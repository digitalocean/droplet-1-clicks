#!/bin/bash
# Configure WireGuard, generate peer configs, write MOTD payload.
set -euo pipefail

# shellcheck source=/dev/null
source /opt/pi-hole-vpn/iface.sh

write_motd() {
  local body="$1"
  mkdir -p /var/lib/digitalocean
  {
    echo "========================================================================="
    printf '%s' "${body}"
    echo
    echo "                                    ❓"
    echo "             Can't scan? Multiple clients? Other questions?"
    echo "                  Run the command below for more info:"
    echo
    echo "                               cat /root/README"
    echo "========================================================================="
    if [ -f /root/.pihole_password ]; then
      echo
      echo "Pi-hole admin password: $(cat /root/.pihole_password)"
      echo "Reset with: pihole setpassword"
    fi
  } > /var/lib/digitalocean/wireguard-motd.txt
  chmod 644 /var/lib/digitalocean/wireguard-motd.txt
}

wg_conf() {
  local nconfs="${1:-1}"
  local print_conf="${2:-false}"
  local IFACE
  IFACE="$(pihole_vpn_public_iface)"

  # Prefer public IPv4 for Endpoint (broader client/network compatibility).
  # Fall back to IPv6 only when no IPv4 is available.
  local server_ip
  server_ip="$(ip -4 a s scope global "${IFACE}" 2>/dev/null | grep 'inet ' | grep -v 'inet 10\.' | awk -F'[ \t/]+' '{print $3}' | head -1)"
  # Metadata fallback (Floating IP / race before iface addresses settle)
  if [ -z "${server_ip}" ]; then
    server_ip="$(curl -fsS --max-time 2 http://169.254.169.254/metadata/v1/interfaces/public/0/ipv4/address 2>/dev/null || true)"
  fi
  if [ -z "${server_ip}" ]; then
    server_ip="$(ip -6 a s scope global "${IFACE}" 2>/dev/null | grep 'inet6 ' | awk -F'[ \t/]+' '{print $3}' | head -1)"
    if [ -n "${server_ip}" ]; then
      server_ip="[${server_ip}]"
    fi
  fi

  local pvk spbk
  pvk="$(wg genkey)"
  spbk="$(printf '%s' "${pvk}" | wg pubkey)"
  local wg0_conf="[Interface]
Address = 10.2.53.1/24, fc10:253::1/32
ListenPort = 51820
PrivateKey = ${pvk}
"
  local output="" i cpbk psk addrs conf dns_only full_vpn
  for i in $(seq "${nconfs}"); do
    pvk="$(wg genkey)"
    cpbk="$(printf '%s' "${pvk}" | wg pubkey)"
    psk="$(wg genpsk)"
    addrs="10.2.53.$((i + 1))/32, fc10:253::$((i + 1))/128"
    conf="\
[Interface]
Address = ${addrs}
DNS = 10.2.53.1, fc10:253::1
PrivateKey = ${pvk}

[Peer]
Endpoint = ${server_ip}:51820
PersistentKeepalive = 25
PublicKey = ${spbk}
PresharedKey = ${psk}"
    dns_only="\
${conf}
AllowedIPs = 10.2.53.1/32, fc10:253::1/128"
    full_vpn="\
${conf}
AllowedIPs = 0.0.0.0/0, ::/0"

    output="${output}\
From client ${i}'s WireGuard app, add a connection for one or both of the
available VPN types by scanning the appropriate code(s) below:

                            ⇒ DNS Only VPN ⇐
$(printf '%s' "${dns_only}" | qrencode -t utf8)
$(if ${print_conf}; then printf '%s\n' "${dns_only}"; fi)

                              ⇒ Full VPN ⇐
$(printf '%s' "${full_vpn}" | qrencode -t utf8)
$(if ${print_conf}; then printf '%s\n' "${full_vpn}"; fi)
"
    wg0_conf="${wg0_conf}
[Peer]
PublicKey = ${cpbk}
PresharedKey = ${psk}
AllowedIPs = ${addrs}
"
  done

  mkdir -p /etc/wireguard
  chmod 700 /etc/wireguard
  printf '%s' "${wg0_conf}" > /etc/wireguard/wg0.conf
  chmod 600 /etc/wireguard/wg0.conf

  # Enable + start via shared helper (handles Debian 13 enable hangs + wants/ link).
  /opt/pi-hole-vpn/ensure-wireguard.sh >&2

  printf '%s' "${output}"
}

# Regen entrypoint: /opt/regen-vpn-keys.sh → this script --regen [N]
if [[ "${1:-}" == "--regen" ]]; then
  nconfs="${2:-1}"
  if [[ -n ${nconfs//[0-9]/} || ${nconfs} -lt 1 ]]; then
    echo "Cannot create '${nconfs}' configs; specify integer >= 1."
    exit 1
  fi
  body="$(wg_conf "${nconfs}" true)"
  write_motd "${body}"
  printf '%s\n' "${body}"
  exit 0
fi

echo "STEP 1: Ensure WireGuard packages..."
export DEBIAN_FRONTEND=noninteractive
if ! command -v wg >/dev/null 2>&1 || ! command -v qrencode >/dev/null 2>&1; then
  apt-get -qqy update
  apt-get -qqy -o Dpkg::Options::="--force-confdef" \
               -o Dpkg::Options::="--force-confold" install \
               qrencode wireguard wireguard-tools
fi

echo "STEP 2: Enable forwarding..."
sysctl --system >/dev/null 2>&1 || true

IFACE="$(pihole_vpn_public_iface)"
echo "STEP 3: WireGuard firewall rules on ${IFACE}..."
# Idempotent: only add rules that are not already present.
ensure_rule() {
  # Usage: ensure_rule <iptables|ip6tables> [table] <chain> <rulespec...>
  local cmd="$1"; shift
  local table="filter"
  if [[ "${1:-}" == "nat" || "${1:-}" == "mangle" || "${1:-}" == "raw" ]]; then
    table="$1"; shift
  fi
  if ! "${cmd}" -t "${table}" -C "$@" >/dev/null 2>&1; then
    "${cmd}" -t "${table}" -A "$@"
  fi
}
for cmd in iptables ip6tables; do
  ensure_rule "${cmd}" nat PREROUTING -i "${IFACE}" -p udp -m multiport --dports 123,1194 -j REDIRECT --to-ports 51820
  ensure_rule "${cmd}" INPUT -i "${IFACE}" -p udp -m udp --dport 51820 -j ACCEPT
  ensure_rule "${cmd}" INPUT -i wg0 -j ACCEPT
  ensure_rule "${cmd}" FORWARD -i wg0 -j ACCEPT
  ensure_rule "${cmd}" nat POSTROUTING -o "${IFACE}" -j MASQUERADE
done
mkdir -p /etc/iptables
iptables-save > /etc/iptables/rules.v4
ip6tables-save > /etc/iptables/rules.v6

echo "STEP 4: Configure WireGuard + MOTD payload..."
nconfs="${1:-1}"
body="$(wg_conf "${nconfs}" false)"
write_motd "${body}"

echo "WireGuard configuration complete."
