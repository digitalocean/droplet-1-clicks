#!/bin/sh
# TLS-aware namespace bootstrap for the DigitalOcean Temporal 1-Click.
# Upstream create-namespace.sh has no TLS client flags; this droplet enables
# TEMPORAL_TLS_REQUIRE_CLIENT_AUTH, so operator calls must present certs.
set -eu

NAMESPACE=${DEFAULT_NAMESPACE:-default}
TEMPORAL_ADDRESS=${TEMPORAL_ADDRESS:-temporal:7233}
MAX_ATTEMPTS=${TEMPORAL_HEALTH_CHECK_MAX_ATTEMPTS:-30}
SLEEP_SECONDS=${TEMPORAL_HEALTH_CHECK_SLEEP_SECONDS:-5}

# This droplet always enables frontend mTLS. Do not fall back to plaintext
# operator calls — that would hang/fail after TEMPORAL_TLS_REQUIRE_CLIENT_AUTH.
if [ -z "${TEMPORAL_TLS_CA:-}" ] || [ -z "${TEMPORAL_TLS_CERT:-}" ] || [ -z "${TEMPORAL_TLS_KEY:-}" ]; then
  echo "temporal: TEMPORAL_TLS_CA/CERT/KEY must be set for create-namespace under mTLS" >&2
  exit 1
fi
for f in "${TEMPORAL_TLS_CA}" "${TEMPORAL_TLS_CERT}" "${TEMPORAL_TLS_KEY}"; do
  if [ ! -f "${f}" ]; then
    echo "temporal: missing TLS file ${f} for create-namespace" >&2
    exit 1
  fi
done
TLS_OPTS="--tls --tls-ca-path ${TEMPORAL_TLS_CA} --tls-cert-path ${TEMPORAL_TLS_CERT} --tls-key-path ${TEMPORAL_TLS_KEY} --tls-server-name ${TEMPORAL_TLS_SERVER_NAME:-do-temporal}"

echo "Waiting for Temporal server port to be available..."
SERVER_HOST=$(echo "$TEMPORAL_ADDRESS" | cut -d: -f1)
SERVER_PORT=$(echo "$TEMPORAL_ADDRESS" | cut -d: -f2)
attempt=1
while ! nc -z -w 10 "$SERVER_HOST" "$SERVER_PORT"; do
  if [ "$attempt" -ge "$MAX_ATTEMPTS" ]; then
    echo "Temporal server port did not become available after $MAX_ATTEMPTS attempts"
    exit 1
  fi

  echo "Temporal server port not ready yet, waiting... (attempt $attempt/$MAX_ATTEMPTS)"
  attempt=$((attempt + 1))
  sleep "$SLEEP_SECONDS"
done
echo "Temporal server port is available"

echo "Waiting for Temporal server to be healthy..."
attempt=1
# shellcheck disable=SC2086
while :; do
  if temporal operator cluster health --address "$TEMPORAL_ADDRESS" $TLS_OPTS; then
    break
  fi

  if [ "$attempt" -ge "$MAX_ATTEMPTS" ]; then
    echo "Server did not become healthy after $MAX_ATTEMPTS attempts"
    exit 1
  fi

  echo "Server not ready yet, waiting... (attempt $attempt/$MAX_ATTEMPTS)"
  attempt=$((attempt + 1))
  sleep "$SLEEP_SECONDS"
done

echo "Server is healthy, creating namespace '$NAMESPACE'..."

attempt=1
# shellcheck disable=SC2086
while :; do
  if temporal operator namespace describe -n "$NAMESPACE" --address "$TEMPORAL_ADDRESS" $TLS_OPTS >/dev/null 2>&1; then
    echo "Namespace '$NAMESPACE' already exists"
    break
  fi

  if temporal operator namespace create -n "$NAMESPACE" --address "$TEMPORAL_ADDRESS" $TLS_OPTS >/dev/null 2>&1; then
    echo "Namespace '$NAMESPACE' created"
    break
  fi

  if [ "$attempt" -ge "$MAX_ATTEMPTS" ]; then
    echo "Failed to create namespace '$NAMESPACE' after $MAX_ATTEMPTS attempts"
    exit 1
  fi

  echo "Namespace operation not ready yet, waiting... (attempt $attempt/$MAX_ATTEMPTS)"
  attempt=$((attempt + 1))
  sleep "$SLEEP_SECONDS"
done
