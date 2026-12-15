#!/bin/bash
# Ensure Unbound is installed, configured for Pi-hole, and running.
set -euo pipefail

export DEBIAN_FRONTEND=noninteractive

echo "STEP 1: Ensure Unbound..."
if ! command -v unbound >/dev/null 2>&1; then
  apt-get -qqy update
  apt-get -qqy -o Dpkg::Options::="--force-confdef" \
               -o Dpkg::Options::="--force-confold" install unbound
fi

# Debian openresolv workaround for Pi-hole + Unbound, then restore host DNS.
# Unbound serves Pi-hole on 127.0.0.1#5335 only — never as the Droplet's :53 resolver.
if systemctl list-unit-files 2>/dev/null | grep -q unbound-resolvconf.service; then
  systemctl disable --now unbound-resolvconf.service >/dev/null 2>&1 || true
fi
if [ -f /etc/resolvconf.conf ]; then
  sed -Ei 's/^unbound_conf=/#unbound_conf=/' /etc/resolvconf.conf || true
fi
rm -f /etc/unbound/unbound.conf.d/resolvconf_resolvers.conf

# Packer already enables unbound. Re-running `systemctl enable` can hang on
# systemd-sysv-install during first boot — only enable if needed, with a timeout.
if ! systemctl is-enabled unbound >/dev/null 2>&1; then
  echo "Enabling unbound (with timeout)..."
  timeout 45 systemctl enable unbound >/dev/null 2>&1 || \
    echo "WARNING: systemctl enable unbound timed out or failed; continuing" >&2
fi

echo "Restarting unbound..."
timeout 45 systemctl restart unbound || timeout 45 systemctl start unbound

# Package hooks often rewrite resolv.conf to 127.0.0.1 — fix before Pi-hole install
/opt/pi-hole-vpn/00-ensure-host-dns.sh

echo "STEP 2: Append Unbound notes to /root/README..."
touch /root/README
perl -C -Mutf8 -i -p0e \
  's/^\n+█▀+\n█ UNBOUND.*UNBOUND █\n▄+█\n//sme' \
  /root/README
cat <<EOF >> /root/README


█▀▀▀▀▀▀▀▀
█ UNBOUND

Unbound is the recursive DNS software used. Consider donating at:

                 nlnetlabs.nl/funding/
                 ▄▄▄▄▄▄▄▄▄▄▄▄▄▄▄▄▄▄▄▄▄

You shouldn't need to do anything for Unbound. The configuration
is based on the Pi-Hole guide found here:

    https://docs.pi-hole.net/guides/dns/unbound/

UNBOUND █
▄▄▄▄▄▄▄▄█
EOF

echo "Unbound setup complete."
