#!/bin/bash
set -euo pipefail

export DEBIAN_FRONTEND=noninteractive

: "${application_version:?application_version is required}"

echo "***********************************"
echo "Setup PocketBase ${application_version}"
echo "***********************************"

useradd --system --shell /usr/sbin/nologin --home /opt/pocketbase pocketbase

mkdir -p /opt/pocketbase
cd /opt/pocketbase
# Releases after v0.40.6 are hosted on ganigeorgiev.com (GitHub archive ends at 0.40.6).
PB_BASE="https://ganigeorgiev.com/meta/pocketbase/pocketbase/download/v${application_version}"
PB_ZIP="pocketbase_${application_version}_linux_amd64.zip"
wget -q "${PB_BASE}/${PB_ZIP}"
wget -q "${PB_BASE}/checksums.txt"
grep " ${PB_ZIP}\$" checksums.txt | sha256sum -c -
unzip -o "${PB_ZIP}"
rm -f "${PB_ZIP}" checksums.txt
chmod +x /opt/pocketbase/pocketbase
chown -R pocketbase:pocketbase /opt/pocketbase

# First-login helpers (provisioned under files/opt); keep root-owned executables.
if [[ -f /opt/pocketbase/create-superuser.sh ]]; then
  chown root:root /opt/pocketbase/create-superuser.sh /opt/pocketbase/installer-url.sh
  chmod 755 /opt/pocketbase/create-superuser.sh /opt/pocketbase/installer-url.sh
fi

touch /var/log/errors.log
chown pocketbase:pocketbase /var/log/errors.log

echo "***********************************"
echo "Install Caddy"
echo "***********************************"

curl -1sLf 'https://dl.cloudsmith.io/public/caddy/stable/gpg.key' | gpg --dearmor -o /usr/share/keyrings/caddy-stable-archive-keyring.gpg
curl -1sLf 'https://dl.cloudsmith.io/public/caddy/stable/debian.deb.txt' | tee /etc/apt/sources.list.d/caddy-stable.list
apt-get update -y
apt-get install -y caddy

# Marketplace Caddyfile is provisioned as Caddyfile.pocketbase so apt install
# does not conflict with the package conffile.
mv /etc/caddy/Caddyfile /etc/caddy/Caddyfile.template
mv /etc/caddy/Caddyfile.pocketbase /etc/caddy/Caddyfile

systemctl enable caddy
systemctl restart caddy

chmod +x /etc/update-motd.d/99-one-click
chmod +x /var/lib/cloud/scripts/per-instance/001_onboot
systemctl daemon-reload
