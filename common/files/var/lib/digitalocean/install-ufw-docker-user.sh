#!/bin/sh
# Install chaifeng/ufw-docker IPv4 rules into /etc/ufw/after.rules so DOCKER-USER
# defers to UFW (`ufw route allow`) for published container ports.
#
# Idempotent: skips if the marker block is already present.
# Does not enable UFW or open any ports — callers add allows / route allows.
#
# Default private LAN subnets match ufw-docker without --docker-subnets.
# IPv6 after6.rules are not modified (IPv4-only, same as most Marketplace droplets).

set -e

AFTER_RULES="${UFW_AFTER_RULES:-/etc/ufw/after.rules}"

if [ ! -f "${AFTER_RULES}" ]; then
  echo "install-ufw-docker-user: ${AFTER_RULES} not found" >&2
  exit 1
fi

if grep -q '^# BEGIN UFW AND DOCKER$' "${AFTER_RULES}"; then
  echo "install-ufw-docker-user: DOCKER-USER block already present in ${AFTER_RULES}"
  exit 0
fi

# Ensure a trailing newline before appending a new iptables table section.
[ -n "$(tail -c1 "${AFTER_RULES}" 2>/dev/null)" ] && echo >>"${AFTER_RULES}"

cat >>"${AFTER_RULES}" <<'EOF'
# BEGIN UFW AND DOCKER
*filter
:ufw-user-forward - [0:0]
:ufw-docker-logging-deny - [0:0]
:DOCKER-USER - [0:0]
-A DOCKER-USER -j ufw-user-forward

-A DOCKER-USER -m conntrack --ctstate RELATED,ESTABLISHED -j RETURN
-A DOCKER-USER -m conntrack --ctstate INVALID -j DROP
-A DOCKER-USER -i docker0 -o docker0 -j ACCEPT

-A DOCKER-USER -j RETURN -s 10.0.0.0/8
-A DOCKER-USER -j RETURN -s 172.16.0.0/12
-A DOCKER-USER -j RETURN -s 192.168.0.0/16

-A DOCKER-USER -j ufw-docker-logging-deny -m conntrack --ctstate NEW -d 10.0.0.0/8
-A DOCKER-USER -j ufw-docker-logging-deny -m conntrack --ctstate NEW -d 172.16.0.0/12
-A DOCKER-USER -j ufw-docker-logging-deny -m conntrack --ctstate NEW -d 192.168.0.0/16

-A DOCKER-USER -j RETURN

-A ufw-docker-logging-deny -m limit --limit 3/min --limit-burst 10 -j LOG --log-prefix "[UFW DOCKER BLOCK] "
-A ufw-docker-logging-deny -j DROP

COMMIT
# END UFW AND DOCKER
EOF

echo "install-ufw-docker-user: installed DOCKER-USER rules into ${AFTER_RULES}"
