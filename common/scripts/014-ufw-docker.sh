#!/bin/sh
# UFW profile for Docker-based 1-Clicks (MP-9247 / VULN-6167).
# Installs DOCKER-USER rules so published ports honor UFW; does not open
# Docker API ports 2375/2376 or set DEFAULT_FORWARD_POLICY=ACCEPT.

set -eu

INSTALL_UFW_DOCKER="${INSTALL_UFW_DOCKER:-/var/lib/digitalocean/install-ufw-docker-user.sh}"

if [ ! -f "${INSTALL_UFW_DOCKER}" ]; then
  echo "ERROR: ${INSTALL_UFW_DOCKER} missing; ensure common/files/var/ is provisioned" >&2
  exit 1
fi

sh "${INSTALL_UFW_DOCKER}"

ufw limit ssh
ufw --force enable
ufw reload || true
