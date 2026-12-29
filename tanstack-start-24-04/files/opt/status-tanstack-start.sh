#!/bin/bash
set -euo pipefail
su - tanstack -c "pm2 status tanstack-start"
systemctl --no-pager --full status nginx || true
