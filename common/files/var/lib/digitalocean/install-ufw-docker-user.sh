#!/bin/sh
# Install chaifeng/ufw-docker DOCKER-USER rules into /etc/ufw/after.rules so
# published container ports are filtered by UFW (`ufw route allow`).
# Idempotent: replaces any existing UFW AND DOCKER block.
# See: https://github.com/chaifeng/ufw-docker (MP-9247 / VULN-6167)

set -eu

AFTER_RULES="${UFW_AFTER_RULES:-/etc/ufw/after.rules}"

if [ ! -f "${AFTER_RULES}" ]; then
  echo "ERROR: ${AFTER_RULES} not found; is ufw installed?" >&2
  exit 1
fi

# Strip a previous install so re-runs stay idempotent.
tmp="$(mktemp)"
sed '/^# BEGIN UFW AND DOCKER$/,/^# END UFW AND DOCKER$/d' "${AFTER_RULES}" > "${tmp}"

# Ensure a trailing newline before we append.
if [ -s "${tmp}" ] && [ "$(tail -c1 "${tmp}" | wc -l)" -eq 0 ]; then
  printf '\n' >> "${tmp}"
fi

cat >> "${tmp}" <<'EOF'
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

mv "${tmp}" "${AFTER_RULES}"
chmod 640 "${AFTER_RULES}"

# Do not force DEFAULT_FORWARD_POLICY=ACCEPT; DOCKER-USER + ufw route allow
# control published ports while keeping the default DROP forward policy.
echo "Installed UFW AND DOCKER rules in ${AFTER_RULES}"
