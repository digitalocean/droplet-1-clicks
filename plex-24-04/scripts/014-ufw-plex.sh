#!/bin/sh
# UFW for Plex: DOCKER-USER bridge + SSH/HTTP/HTTPS + Plex remote-access port.
# Caddy runs on the host (INPUT allows). After claim, compose publishes
# 32400:32400 for Remote Access — that needs INPUT + `ufw route allow` on
# container port 32400. Extra Docker -p / compose publishes need
# `ufw route allow` on the container port (or bind 127.0.0.1 / Cloud Firewall).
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
ufw allow 32400/tcp
# Route allow: DOCKER-USER matches the *container* port after DNAT (32400:32400).
ufw route allow proto tcp from any to any port 32400

ufw --force enable
ufw reload
