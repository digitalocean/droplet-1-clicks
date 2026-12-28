#!/bin/bash
set -euo pipefail

## Final cookie/mnesia wipe after common/scripts/900-cleanup.sh (apt-get upgrade).
## Ensures any cookie recreated by a rabbitmq-server upgrade/reconfigure is not
## baked into the snapshot (MP-9242 / VULN-6173).
systemctl stop rabbitmq-server 2>/dev/null || true
systemctl disable rabbitmq-server 2>/dev/null || true
systemctl mask rabbitmq-server 2>/dev/null || true
rm -f /var/lib/rabbitmq/.erlang.cookie /root/.erlang.cookie
rm -rf /var/lib/rabbitmq/mnesia/*
