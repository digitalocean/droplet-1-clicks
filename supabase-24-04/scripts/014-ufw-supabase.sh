#!/bin/sh
# UFW for Supabase: DOCKER-USER bridge + SSH/HTTP/HTTPS.
# Nginx runs on the host (INPUT allows). Kong/Supavisor bind 127.0.0.1 via
# docker-compose.override.yml (MP-9240); no ufw route allow for those ports.
# Extra Docker -p / compose publishes need `ufw route allow` on the container
# port (or bind 127.0.0.1 / Cloud Firewall).
# MP-9247 / MP-9297. Does not open Docker API ports 2375/2376.

set -e

if [ -x /var/lib/digitalocean/install-ufw-docker-user.sh ]; then
  /var/lib/digitalocean/install-ufw-docker-user.sh
elif [ -f /var/lib/digitalocean/install-ufw-docker-user.sh ]; then
  sh /var/lib/digitalocean/install-ufw-docker-user.sh
else
  echo "014-ufw-supabase: missing /var/lib/digitalocean/install-ufw-docker-user.sh" >&2
  exit 1
fi

ufw limit ssh
ufw allow http
ufw allow https

ufw --force enable
ufw reload
