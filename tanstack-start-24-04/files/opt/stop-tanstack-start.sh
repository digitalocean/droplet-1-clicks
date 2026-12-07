#!/bin/bash
set -euo pipefail
su - tanstack -c "pm2 stop tanstack-start"
