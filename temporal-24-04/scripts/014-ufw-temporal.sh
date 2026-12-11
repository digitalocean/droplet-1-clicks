#!/bin/sh
# Temporal 1-Click: DOCKER-USER bridge + SSH + gRPC (7233).
# UI binds 127.0.0.1:8080 (SSH tunnel). Extra Docker -p / compose publishes need
# `ufw route allow` on the container port (or bind 127.0.0.1 / Cloud Firewall).
# MP-9247 / MP-9265. Does not open Docker API ports 2375/2376.
# Do not set DEFAULT_FORWARD_POLICY=ACCEPT; DOCKER-USER + route allows govern
# published ports.

set -e

if [ -x /var/lib/digitalocean/install-ufw-docker-user.sh ]; then
  /var/lib/digitalocean/install-ufw-docker-user.sh
elif [ -f /var/lib/digitalocean/install-ufw-docker-user.sh ]; then
  sh /var/lib/digitalocean/install-ufw-docker-user.sh
else
  echo "014-ufw-temporal: missing /var/lib/digitalocean/install-ufw-docker-user.sh" >&2
  exit 1
fi

ufw limit ssh
ufw allow 7233/tcp comment 'Temporal gRPC'
# Route allow: DOCKER-USER matches the *container* port after DNAT (7233:7233).
ufw route allow proto tcp from any to any port 7233 comment 'Temporal gRPC (Docker)'

ufw --force enable
ufw reload
