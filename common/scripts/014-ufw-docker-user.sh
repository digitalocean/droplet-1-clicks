#!/bin/sh
# Packer-callable wrapper: install DOCKER-USER rules only (no UFW enable).
# Product scripts that manage their own UFW allows should list this before
# their setup script, or call /var/lib/digitalocean/install-ufw-docker-user.sh.

set -eu

INSTALL_UFW_DOCKER="${INSTALL_UFW_DOCKER:-/var/lib/digitalocean/install-ufw-docker-user.sh}"

if [ ! -f "${INSTALL_UFW_DOCKER}" ]; then
  echo "ERROR: ${INSTALL_UFW_DOCKER} missing; ensure common/files/var/ is provisioned" >&2
  exit 1
fi

sh "${INSTALL_UFW_DOCKER}"
