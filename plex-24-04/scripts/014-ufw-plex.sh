#!/bin/sh
# UFW for Plex: DOCKER-USER bridge + SSH/HTTP/HTTPS at image build.
# Caddy runs on the host (INPUT allows). Port 32400 stays closed until claim;
# /opt/enable-plex-proxy.sh opens INPUT + `ufw route allow` on container port
# 32400 when it rewrites compose to 32400:32400 for Remote Access.
# Extra Docker -p / compose publishes need `ufw route allow` on the container
# port (or bind 127.0.0.1 / Cloud Firewall).
# MP-9247 / MP-9295. Does not open Docker API ports 2375/2376.

set -e

if [ -x /var/lib/digitalocean/install-ufw-docker-user.sh ]; then
  /var/lib/digitalocean/install-ufw-docker-user.sh
elif [ -f /var/lib/digitalocean/install-ufw-docker-user.sh ]; then
  sh /var/lib/digitalocean/install-ufw-docker-user.sh
else
  echo "014-ufw-plex: missing /var/lib/digitalocean/install-ufw-docker-user.sh" >&2
  exit 1
fi

ufw limit ssh
ufw allow http
ufw allow https

ufw --force enable
ufw reload
