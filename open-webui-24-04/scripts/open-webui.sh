#!/bin/sh
set -eu

# Open WebUI publishes host 3000 -> container 8080 (MP-9247: DOCKER-USER + route)
sh /var/lib/digitalocean/install-ufw-docker-user.sh
ufw allow 3000
ufw route allow proto tcp from any to any port 8080 comment 'Open WebUI'
ufw limit ssh/tcp
ufw --force enable
ufw reload || true

OPEN_WEBUI_IMAGE="ghcr.io/open-webui/open-webui:v${application_version}"

# Pull only at build; container create is deferred to first boot so each
# droplet gets a unique WEBUI_SECRET_KEY and a fresh data volume (MP-9246).
echo "==> Pulling Open WebUI ${application_version} (start deferred to first boot)..."
docker pull "${OPEN_WEBUI_IMAGE}"

# Host-only image pin (not passed into the container)
printf '%s\n' "${OPEN_WEBUI_IMAGE}" > /opt/open-webui.image
chmod 644 /opt/open-webui.image
chown root:root /opt/open-webui.image

# Container env only — secret is appended on first boot
umask 077
cat > /opt/open-webui.env <<EOF
DATABASE_POOL_SIZE=8
DATABASE_SQLITE_PRAGMA_CACHE_SIZE=-2000
DATABASE_SQLITE_PRAGMA_MMAP_SIZE=0
EOF
chmod 600 /opt/open-webui.env
chown root:root /opt/open-webui.env

chmod +x /opt/start-open-webui.sh
chmod +x /opt/update-open-webui.sh
chmod +x /etc/update-motd.d/99-one-click
chmod +x /var/lib/cloud/scripts/per-instance/001_onboot

echo "==> Open WebUI setup complete (container not started at build)."
