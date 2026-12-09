#!/bin/sh
# Temporal 1-Click: SSH + gRPC only. UI is loopback via SSH tunnel (no public HTTP/HTTPS).
# Keep Docker forward policy (same as github-action-runner); do not open 2375/2376.

sed -e 's|DEFAULT_FORWARD_POLICY=.*|DEFAULT_FORWARD_POLICY="ACCEPT"|g' \
    -i /etc/default/ufw

ufw limit ssh
ufw allow 7233/tcp comment 'Temporal gRPC'
ufw --force enable
