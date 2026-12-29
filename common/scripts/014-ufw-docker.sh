#!/bin/sh
# UFW for Docker-based 1-Clicks: install DOCKER-USER bridge, SSH only.
# Intended public ports belong in each app's own UFW / `ufw route allow` lines.
# Does not open Docker API ports 2375/2376.
# MP-9247: do not set DEFAULT_FORWARD_POLICY=ACCEPT; DOCKER-USER + route allows
# govern published ports. Verify container networking on a rebuilt droplet.

set -e

if [ -x /var/lib/digitalocean/install-ufw-docker-user.sh ]; then
  /var/lib/digitalocean/install-ufw-docker-user.sh
elif [ -f /var/lib/digitalocean/install-ufw-docker-user.sh ]; then
  sh /var/lib/digitalocean/install-ufw-docker-user.sh
else
  echo "014-ufw-docker: missing /var/lib/digitalocean/install-ufw-docker-user.sh" >&2
  exit 1
fi

ufw limit ssh
ufw --force enable
ufw reload
