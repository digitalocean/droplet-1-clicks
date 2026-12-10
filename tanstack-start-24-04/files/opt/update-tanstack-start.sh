#!/bin/bash
set -euo pipefail

APP_DIR="/var/www/app"

su - tanstack -c "cd ${APP_DIR} && npm install && npm run build && pm2 restart tanstack-start && pm2 save"

echo "TanStack Start app rebuilt and restarted."
