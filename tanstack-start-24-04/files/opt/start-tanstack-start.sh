#!/bin/bash
set -euo pipefail
su - tanstack -c "cd /var/www/app && pm2 start ecosystem.config.cjs || pm2 restart tanstack-start"
