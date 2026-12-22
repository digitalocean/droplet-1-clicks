#!/bin/sh
# UFW for Apache Superset: DOCKER-USER bridge + SSH/HTTP/HTTPS + docker0:5432.
# Caddy runs on the host (INPUT allows). Superset binds 127.0.0.1:8088.
# Extra Docker -p / compose publishes need `ufw route allow` on the container port
# (or bind 127.0.0.1 / use a Cloud Firewall). MP-9247 / MP-9306.
# Does not open Docker API ports 2375/2376.

set -e

if [ -x /var/lib/digitalocean/install-ufw-docker-user.sh ]; then
  /var/lib/digitalocean/install-ufw-docker-user.sh
elif [ -f /var/lib/digitalocean/install-ufw-docker-user.sh ]; then
  sh /var/lib/digitalocean/install-ufw-docker-user.sh
else
  echo "014-ufw-superset: missing /var/lib/digitalocean/install-ufw-docker-user.sh" >&2
  exit 1
fi

ufw limit ssh
ufw allow http
ufw allow https
ufw allow in on docker0 to any port 5432 proto tcp comment 'PostgreSQL from Docker bridge'

ufw --force enable
ufw reload
