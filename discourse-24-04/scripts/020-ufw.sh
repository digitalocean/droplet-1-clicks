#!/bin/sh
# UFW for Discourse 1-Click (MP-9247 / MP-9286).
# Discourse publishes 80:80 and 443:443 via Docker; DOCKER-USER + route allows
# keep accidental -p / compose publishes filtered unless explicitly routed.
set -e

if [ -x /var/lib/digitalocean/install-ufw-docker-user.sh ]; then
  /var/lib/digitalocean/install-ufw-docker-user.sh
elif [ -f /var/lib/digitalocean/install-ufw-docker-user.sh ]; then
  sh /var/lib/digitalocean/install-ufw-docker-user.sh
else
  echo "020-ufw: missing /var/lib/digitalocean/install-ufw-docker-user.sh" >&2
  exit 1
fi

# Intended public ports only: Discourse container nginx on 80/443
ufw allow 80/tcp comment 'HTTP'
ufw allow 443/tcp comment 'HTTPS'
ufw limit ssh/tcp
# Route allows: DOCKER-USER matches the *container* port after DNAT
ufw route allow proto tcp from any to any port 80 comment 'HTTP (Docker)'
ufw route allow proto tcp from any to any port 443 comment 'HTTPS (Docker)'
ufw --force enable
