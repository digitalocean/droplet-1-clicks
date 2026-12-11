#!/bin/sh
# UFW for Keycloak 1-Click (MP-9247 / MP-9289).
# Keycloak runs with --network=host, so intended app ports use UFW INPUT allows.
# Install DOCKER-USER so any extra -p / compose publishes honor ufw route allow.
set -e

if [ -x /var/lib/digitalocean/install-ufw-docker-user.sh ]; then
  /var/lib/digitalocean/install-ufw-docker-user.sh
elif [ -f /var/lib/digitalocean/install-ufw-docker-user.sh ]; then
  sh /var/lib/digitalocean/install-ufw-docker-user.sh
else
  echo "020-ufw: missing /var/lib/digitalocean/install-ufw-docker-user.sh" >&2
  exit 1
fi

ufw limit ssh
ufw allow 'Nginx Full'
# Keycloak HTTPS admin console (host-network bind on 8443)
ufw allow 8443/tcp comment 'Keycloak HTTPS'
# Do not open 9000 (management/health) — bound to 127.0.0.1 in onboot.

ufw --force enable
ufw reload
