#!/bin/bash
# Resolve the Droplet's primary public network interface (not hard-coded eth0).
# shellcheck disable=SC2034

pihole_vpn_public_iface() {
  local iface=""

  # Default IPv4 route device (works for eth0, ens3, enp0s3, …)
  iface="$(ip -4 route show default 2>/dev/null | awk '{for (i=1;i<=NF;i++) if ($i=="dev") {print $(i+1); exit}}')"

  if [ -z "${iface}" ]; then
    iface="$(ip -6 route show default 2>/dev/null | awk '{for (i=1;i<=NF;i++) if ($i=="dev") {print $(i+1); exit}}')"
  fi

  if [ -z "${iface}" ] || [ ! -d "/sys/class/net/${iface}" ]; then
    # Last resorts
    for candidate in eth0 ens3 enp0s3; do
      if [ -d "/sys/class/net/${candidate}" ]; then
        iface="${candidate}"
        break
      fi
    done
  fi

  if [ -z "${iface}" ]; then
    echo "ERROR: could not determine public network interface" >&2
    return 1
  fi

  printf '%s\n' "${iface}"
  mkdir -p /var/lib/digitalocean
  printf '%s\n' "${iface}" > /var/lib/digitalocean/public-iface
}
