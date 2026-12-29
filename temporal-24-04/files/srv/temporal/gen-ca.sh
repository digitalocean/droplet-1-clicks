#!/bin/bash
set -euo pipefail

COMPANY_NAME="${COMPANY_NAME:-digitalocean}"
CN="${COMPANY_NAME,,}"

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
PUBLIC_DIR="${TEMPORAL_LOCAL_CERT_DIR:-${SCRIPT_DIR}/certs/public}"
PRIVATE_DIR="${TEMPORAL_LOCAL_KEY_DIR:-${SCRIPT_DIR}/certs/private}"
SECRETS_DIR="${TEMPORAL_SECRETS_DIR:-${SCRIPT_DIR}/secrets}"
CLIENT_EXPORT_DIR="${TEMPORAL_CLIENT_EXPORT_DIR:-/root/temporal-client}"

mkdir -p "${PUBLIC_DIR}" "${PRIVATE_DIR}" "${SECRETS_DIR}" "${CLIENT_EXPORT_DIR}"

# Callers (e.g. 001_onboot) may set umask 077 for password files. Force a predictable
# creation mask here; secure_cert_permissions still applies the final modes.
umask 022

# temporalio/server, admin-tools and ui run as uid/gid 1000 and must read leaf keys
# (mode 640). Fail closed if we cannot make gid 1000 own the group on those files.
secure_cert_permissions() {
  chmod 755 "${PUBLIC_DIR}"
  chmod 750 "${PRIVATE_DIR}" "${SECRETS_DIR}" "${CLIENT_EXPORT_DIR}"
  chmod 644 "${PUBLIC_DIR}/ca.cert" "${PUBLIC_DIR}/cluster.pem" "${PUBLIC_DIR}/client.pem"
  if [ -f "${SECRETS_DIR}/ca.key" ]; then
    chmod 600 "${SECRETS_DIR}/ca.key"
  fi
  if [ -f "${SECRETS_DIR}/ca.srl" ]; then
    chmod 600 "${SECRETS_DIR}/ca.srl"
  fi
  if [ -f "${CLIENT_EXPORT_DIR}/client.pfx" ]; then
    chmod 600 "${CLIENT_EXPORT_DIR}/client.pfx"
  fi
  chmod 640 "${PRIVATE_DIR}/cluster.key" "${PRIVATE_DIR}/client.key"

  if ! getent group 1000 >/dev/null 2>&1; then
    groupadd -g 1000 temporal-keys
  fi
  chgrp 1000 "${PRIVATE_DIR}/cluster.key" "${PRIVATE_DIR}/client.key"
}

if [ -f "${PUBLIC_DIR}/ca.cert" ] &&
   [ -f "${PUBLIC_DIR}/cluster.pem" ] &&
   [ -f "${PUBLIC_DIR}/client.pem" ] &&
   [ -f "${PRIVATE_DIR}/cluster.key" ] &&
   [ -f "${PRIVATE_DIR}/client.key" ]; then
  echo "temporal: certificates already exist; ensuring permissions"
  secure_cert_permissions
  exit 0
fi

echo "temporal: generating non-interactive mTLS materials"

# Generate a private key and certificate for a test certificate authority.
openssl genrsa -out "${SECRETS_DIR}/ca.key" 4096
openssl req -new -x509 -key "${SECRETS_DIR}/ca.key" -sha256 \
  -subj "/C=US/ST=WA/O=${CN}" -days 365 \
  -out "${PUBLIC_DIR}/ca.cert"

# Generate a private key and certificate for cluster.
openssl genrsa -out "${PRIVATE_DIR}/cluster.key" 4096
openssl req -new -key "${PRIVATE_DIR}/cluster.key" \
  -out "${SECRETS_DIR}/cluster.csr" -config "${SCRIPT_DIR}/cluster-cert.conf"
openssl x509 -req -in "${SECRETS_DIR}/cluster.csr" \
  -CA "${PUBLIC_DIR}/ca.cert" -CAkey "${SECRETS_DIR}/ca.key" \
  -CAcreateserial -CAserial "${SECRETS_DIR}/ca.srl" \
  -out "${PUBLIC_DIR}/cluster.pem" -days 365 -sha256 \
  -extfile "${SCRIPT_DIR}/cluster-cert.conf" -extensions req_ext

# Generate a private key and certificate for clients.
openssl req -newkey rsa:4096 -nodes \
  -keyout "${PRIVATE_DIR}/client.key" \
  -out "${SECRETS_DIR}/client.csr" \
  -config "${SCRIPT_DIR}/client-cert.conf"
openssl x509 -req -in "${SECRETS_DIR}/client.csr" \
  -CA "${PUBLIC_DIR}/ca.cert" -CAkey "${SECRETS_DIR}/ca.key" \
  -CAcreateserial -CAserial "${SECRETS_DIR}/ca.srl" \
  -out "${PUBLIC_DIR}/client.pem" -days 365 -sha256 \
  -extfile "${SCRIPT_DIR}/client-cert.conf" -extensions req_ext

# Keep passwordless client archive root-only and out of container mounts.
openssl pkcs12 -export \
  -out "${CLIENT_EXPORT_DIR}/client.pfx" \
  -inkey "${PRIVATE_DIR}/client.key" \
  -in "${PUBLIC_DIR}/client.pem" \
  -keypbe NONE -certpbe NONE -passout pass:

rm -f "${SECRETS_DIR}/cluster.csr" "${SECRETS_DIR}/client.csr"

secure_cert_permissions
