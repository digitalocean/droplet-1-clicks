#!/bin/bash
set -euo pipefail

echo "Starting Nod..."
# 0.10+ self-host stack (server + browser + workspace) can exceed 5 minutes on first up.
/opt/nod-compose.sh up -d --wait --wait-timeout 600
echo "Nod started."
