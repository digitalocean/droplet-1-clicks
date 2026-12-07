#!/bin/sh
# Temporal 1-Click: SSH + gRPC only. UI is loopback via SSH tunnel (no public HTTP/HTTPS).

ufw limit ssh
ufw allow 7233/tcp comment 'Temporal gRPC'
ufw --force enable
