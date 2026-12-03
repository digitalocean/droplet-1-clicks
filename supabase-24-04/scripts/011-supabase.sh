#!/bin/sh

# Install Docker Compose plugin from Docker's official repository
apt-get -y update
apt-get -y install docker-compose-plugin
systemctl start docker
systemctl enable docker

# Clone a pinned Supabase release for stable self-hosting
mkdir -p /srv/supabase
cd /srv/supabase
git clone --depth 1 --branch "$application_version" https://github.com/supabase/supabase
cd supabase/docker
cp .env.example .env

# Install SSL tooling
snap install core && snap refresh core
snap install --classic certbot
ln -sf /snap/bin/certbot /usr/bin/certbot

chmod +x /var/supabase/supabase-setup.sh \
  /var/lib/digitalocean/setup-dbaas.sh \
  /var/lib/digitalocean/prepare-logflare-ssl.sh \
  /var/lib/digitalocean/mitigate-nginx2root.sh \
  /var/lib/cloud/scripts/per-instance/001_onboot \
  /etc/update-motd.d/99-one-click

# MP-9240: localhost-only publish for Kong + Supavisor (UFW bypass via Docker).
# Install as docker-compose.override.yml so bare `docker compose up` auto-loads it.
PORTS_OVERRIDE_SRC="/var/lib/digitalocean/docker-compose.do-ports.yml"
PORTS_OVERRIDE_DST="/srv/supabase/supabase/docker/docker-compose.override.yml"
if [ ! -f "${PORTS_OVERRIDE_SRC}" ]; then
  echo "ERROR: missing ${PORTS_OVERRIDE_SRC}" >&2
  exit 1
fi
cp -f "${PORTS_OVERRIDE_SRC}" "${PORTS_OVERRIDE_DST}"

# CVE-2026-123007: Kong inside the stack must not advertise HTTP/2 on TLS listeners.
/var/lib/digitalocean/mitigate-nginx2root.sh /srv/supabase/supabase/docker

# Bake Logflare Managed-DB SSL patch into the image so first boot does not depend
# on a fragile docker pull during onboot.
/var/lib/digitalocean/prepare-logflare-ssl.sh /srv/supabase/supabase/docker
