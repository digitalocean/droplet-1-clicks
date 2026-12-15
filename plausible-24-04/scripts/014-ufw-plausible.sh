#!/bin/sh
# UFW for Plausible: DOCKER-USER bridge + SSH/HTTP/HTTPS.
# Caddy runs on the host (INPUT allows). Plausible itself binds 127.0.0.1:8000.
# Extra Docker -p / compose publishes need `ufw route allow` on the container port
# (or bind 127.0.0.1 / use a Cloud Firewall). MP-9247 / MP-9294.
# Does not open Docker API ports 2375/2376.

set -e

if [ -x /var/lib/digitalocean/install-ufw-docker-user.sh ]; then
  /var/lib/digitalocean/install-ufw-docker-user.sh
elif [ -f /var/lib/digitalocean/install-ufw-docker-user.sh ]; then
  sh /var/lib/digitalocean/install-ufw-docker-user.sh
else
  echo "014-ufw-plausible: missing /var/lib/digitalocean/install-ufw-docker-user.sh" >&2
  exit 1
fi

ufw limit ssh
ufw allow http
ufw allow https

ufw --force enable
ufw reload
