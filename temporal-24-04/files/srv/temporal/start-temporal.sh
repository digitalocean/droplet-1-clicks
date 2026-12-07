#!/bin/bash
set -euo pipefail

# TEMPORAL_TLS_CERTS_DIR and TEMPORAL_TLS_KEYS_DIR are used in docker-compose.yml
# to point to the certificate and key locations within the container
export TEMPORAL_TLS_CERTS_DIR=/etc/temporal/config/certs
export TEMPORAL_TLS_KEYS_DIR=/etc/temporal/config/keys

# TEMPORAL_LOCAL_CERT_DIR and TEMPORAL_LOCAL_KEY_DIR are used in
# docker-compose.yml for read-only certificate/key file mounts.
export TEMPORAL_LOCAL_CERT_DIR=/srv/temporal/certs/public
export TEMPORAL_LOCAL_KEY_DIR=/srv/temporal/certs/private

export TEMPORAL_CLI_TLS_DISABLE_HOST_VERIFICATION=false

# Fail closed: server is configured with TEMPORAL_TLS_REQUIRE_CLIENT_AUTH=true,
# so compose must not start without the certs produced by gen-ca.sh.
required_certs=(
  "${TEMPORAL_LOCAL_CERT_DIR}/ca.cert"
  "${TEMPORAL_LOCAL_CERT_DIR}/cluster.pem"
  "${TEMPORAL_LOCAL_CERT_DIR}/client.pem"
  "${TEMPORAL_LOCAL_KEY_DIR}/cluster.key"
  "${TEMPORAL_LOCAL_KEY_DIR}/client.key"
)
for cert in "${required_certs[@]}"; do
  if [ ! -f "${cert}" ]; then
    echo "temporal: missing TLS material ${cert}; run gen-ca.sh before start-temporal.sh" >&2
    exit 1
  fi
done

# Wait only on long-running / setup services. Including temporal-create-namespace in
# `compose up --wait` makes Compose exit non-zero when that one-shot exits 0.
docker compose up -d --wait --wait-timeout 600 \
  postgresql elasticsearch temporal-admin-tools-setup \
  temporal temporal-ui temporal-admin-tools

# Start namespace bootstrap separately; fail closed until it exits 0.
docker compose up -d temporal-create-namespace
echo "temporal: waiting for default namespace bootstrap..."
deadline=$((SECONDS + 180))
while true; do
  status="$(docker inspect -f '{{.State.Status}}:{{.State.ExitCode}}' temporal-create-namespace 2>/dev/null || echo 'missing:1')"
  if [ "${status}" = "exited:0" ]; then
    echo "temporal: default namespace bootstrap complete"
    break
  fi
  if [ "${SECONDS}" -ge "${deadline}" ]; then
    echo "temporal: create-namespace did not complete successfully (status=${status}); see docker logs temporal-create-namespace" >&2
    exit 1
  fi
  sleep 2
done

