#!/bin/bash
set -euo pipefail

APP_DIR=/var/www/app
ECOSYSTEM="${APP_DIR}/ecosystem.config.cjs"
OPT_ECOSYSTEM=/opt/tanstack-start-ecosystem.config.cjs

# Documented wipe/replace removes /var/www/app/ecosystem.config.cjs; restore from /opt.
if [ ! -f "${ECOSYSTEM}" ]; then
  if [ ! -f "${OPT_ECOSYSTEM}" ]; then
    echo "Missing ${ECOSYSTEM} and ${OPT_ECOSYSTEM}" >&2
    exit 1
  fi
  cp "${OPT_ECOSYSTEM}" "${ECOSYSTEM}"
  chown tanstack:tanstack "${ECOSYSTEM}"
fi

su - tanstack -c "cd ${APP_DIR} && pm2 start ecosystem.config.cjs || pm2 restart tanstack-start"
