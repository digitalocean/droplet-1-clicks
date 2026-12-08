#!/bin/bash
set -euo pipefail

APP_DIR=/var/www/app
ECOSYSTEM="${APP_DIR}/ecosystem.config.cjs"
OPT_ECOSYSTEM=/opt/tanstack-start-ecosystem.config.cjs

# Documented wipe/replace removes /var/www/app/ecosystem.config.cjs; restore from /opt.
# Never root-create/chown under the app-owned tree: a dangling symlink would let
# cp/chown operate on a privileged referent (PrivEsc).
if [ -L "${ECOSYSTEM}" ]; then
  echo "Refusing ${ECOSYSTEM}: path is a symlink" >&2
  exit 1
fi
if [ ! -e "${ECOSYSTEM}" ]; then
  if [ ! -f "${OPT_ECOSYSTEM}" ]; then
    echo "Missing ${ECOSYSTEM} and ${OPT_ECOSYSTEM}" >&2
    exit 1
  fi
  # Write as tanstack so restore cannot create/own files outside the app tree.
  runuser -u tanstack -- cp "${OPT_ECOSYSTEM}" "${ECOSYSTEM}"
fi

su - tanstack -c "cd ${APP_DIR} && pm2 start ecosystem.config.cjs || pm2 restart tanstack-start"
