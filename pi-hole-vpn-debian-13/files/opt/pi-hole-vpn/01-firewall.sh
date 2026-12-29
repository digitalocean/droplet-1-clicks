#!/bin/bash
# Baseline host firewall: SSH + WireGuard UDP only on the public interface.
set -euo pipefail

# shellcheck source=/dev/null
source /opt/pi-hole-vpn/iface.sh
IFACE="$(pihole_vpn_public_iface)"
echo "Configuring baseline firewall on ${IFACE}..."

for chain in INPUT FORWARD OUTPUT; do
  for cmd in iptables ip6tables; do
    "${cmd}" -P "${chain}" ACCEPT
  done
done
for chain in PREROUTING INPUT OUTPUT POSTROUTING; do
  for cmd in iptables ip6tables; do
    "${cmd}" -P "${chain}" ACCEPT -t nat
  done
done

for cmd in iptables ip6tables; do
  "${cmd}" -F
  "${cmd}" -F -t nat
  "${cmd}" -A INPUT -i "${IFACE}" -m conntrack --ctstate RELATED,ESTABLISHED -j ACCEPT
  "${cmd}" -A INPUT -i "${IFACE}" -p tcp -m tcp ! --dport 22 -j DROP
  "${cmd}" -A INPUT -i "${IFACE}" -p udp -m udp ! --dport 51820 -j DROP
  # Softer than the old 6/60s lockout — rapid retries during first boot looked like "can't connect"
  "${cmd}" -A INPUT -i "${IFACE}" -p tcp -m tcp --dport 22 -m recent --update --seconds 30 --hitcount 20 --name SSH --rsource -j DROP
  "${cmd}" -A INPUT -i "${IFACE}" -p tcp -m tcp --dport 22 -m recent --set --name SSH --rsource -j ACCEPT
  "${cmd}" -A INPUT -i lo -j ACCEPT
  "${cmd}" -P INPUT DROP
  "${cmd}" -A FORWARD -m conntrack --ctstate RELATED,ESTABLISHED -j ACCEPT
  "${cmd}" -P FORWARD DROP
done

iptables  -A INPUT -p icmp -m limit --limit 60/minute --limit-burst 120 -j ACCEPT
ip6tables -A INPUT -p ipv6-icmp -m limit --limit 60/minute --limit-burst 120 -j ACCEPT

mkdir -p /etc/iptables
iptables -Z -t nat
iptables -Z
iptables-save > /etc/iptables/rules.v4
ip6tables -Z -t nat
ip6tables -Z
ip6tables-save > /etc/iptables/rules.v6

echo "Baseline firewall ready."
