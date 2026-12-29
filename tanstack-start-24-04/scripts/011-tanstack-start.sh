#!/bin/bash
set -euo pipefail

APPLICATION_VERSION="${application_version:?application_version is required}"
TANSTACK_CLI_VERSION="${TANSTACK_CLI_VERSION:?TANSTACK_CLI_VERSION is required}"
PM2_VERSION="${PM2_VERSION:?PM2_VERSION is required}"
APP_DIR="/var/www/app"
APP_USER="tanstack"

# Create the application user
useradd --home-dir "/home/${APP_USER}" \
        --shell /bin/bash \
        --create-home \
        --system \
        "${APP_USER}"

# Do not grant sudo — manage the app via root + /opt helpers or `sudo -u tanstack`.
chown -R "${APP_USER}:" "/home/${APP_USER}"

mkdir -p "${APP_DIR}"
chown -R "${APP_USER}:${APP_USER}" /var/www

# Scaffold a TanStack Start starter with Nitro (Node) deployment
su - "${APP_USER}" -c "export TANSTACK_CLI_TELEMETRY_DISABLED=1 CI=1; \
  npx --yes @tanstack/cli@${TANSTACK_CLI_VERSION} create app \
  --target-dir ${APP_DIR} \
  --deployment nitro \
  --package-manager npm \
  --framework React \
  --no-git \
  --no-intent \
  -y \
  --force"

# Pin TanStack Start and ensure production start script
su - "${APP_USER}" -c "cd ${APP_DIR} && \
  npm install @tanstack/react-start@${APPLICATION_VERSION} && \
  npm pkg set scripts.start='node .output/server/index.mjs' && \
  npm run build"

# Install PM2 and helper scripts
npm install --global "pm2@${PM2_VERSION}"

chmod +x /opt/start-tanstack-start.sh \
         /opt/stop-tanstack-start.sh \
         /opt/restart-tanstack-start.sh \
         /opt/status-tanstack-start.sh \
         /opt/update-tanstack-start.sh \
         /etc/update-motd.d/99-one-click \
         /var/lib/cloud/scripts/per-instance/001_onboot

cp /opt/tanstack-start-ecosystem.config.cjs "${APP_DIR}/ecosystem.config.cjs"
chown "${APP_USER}:${APP_USER}" "${APP_DIR}/ecosystem.config.cjs"

# Start the sample app under PM2 as the tanstack user (localhost:3000)
su - "${APP_USER}" -c "cd ${APP_DIR} && pm2 start ecosystem.config.cjs"
env "PATH=${PATH}:/usr/bin" /usr/lib/node_modules/pm2/bin/pm2 startup systemd -u "${APP_USER}" --hp "/home/${APP_USER}"
su - "${APP_USER}" -c "pm2 save"

# Enable and reload nginx with the reverse-proxy site
systemctl enable nginx
systemctl restart nginx
