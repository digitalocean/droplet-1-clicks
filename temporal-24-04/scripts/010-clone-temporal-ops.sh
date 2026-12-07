#!/bin/bash
# Clone temporal-server-operations compose at the resolved main commit (Odoo-style).
# Resolve refs/heads/main tip at build time, shallow-fetch that SHA, then fail closed
# unless TEMPORAL_VERSION is concrete semver and required compose scripts exist.
set -Eeuo pipefail

OPS_REPO="https://github.com/temporalio/temporal-server-operations.git"
OPS_DIR=/tmp/temporal-server-operations
DEST_DIR=/srv/temporal

OPS_REF="$(git ls-remote "${OPS_REPO}" refs/heads/main | awk '{print $1}' | head -1)"
if [ -z "${OPS_REF}" ] || [ "${#OPS_REF}" -lt 40 ]; then
  echo "temporal: failed to resolve temporal-server-operations main SHA" >&2
  exit 1
fi
echo "temporal: resolved temporal-server-operations main → ${OPS_REF}"

rm -rf "${OPS_DIR}" "${DEST_DIR}"
mkdir -p "${OPS_DIR}"
git -C "${OPS_DIR}" init
git -C "${OPS_DIR}" remote add origin "${OPS_REPO}"
git -C "${OPS_DIR}" fetch --depth 1 origin "${OPS_REF}"
git -C "${OPS_DIR}" checkout --force FETCH_HEAD

if [ ! -f "${OPS_DIR}/compose/.env" ]; then
  echo "temporal: compose/.env missing at ref ${OPS_REF}" >&2
  exit 1
fi

TEMPORAL_VERSION="$(sed -n 's/^TEMPORAL_VERSION=//p' "${OPS_DIR}/compose/.env" | head -1)"
TEMPORAL_VERSION="${TEMPORAL_VERSION#v}"
if [[ ! "${TEMPORAL_VERSION}" =~ ^[0-9]+\.[0-9]+(\.[0-9]+)?$ ]]; then
  echo "temporal: compose/.env TEMPORAL_VERSION must be semver at ref ${OPS_REF}; got '${TEMPORAL_VERSION}'" >&2
  exit 1
fi

if [ ! -f "${OPS_DIR}/compose/scripts/setup-postgres-es.sh" ]; then
  echo "temporal: compose/scripts/setup-postgres-es.sh missing at ref ${OPS_REF}" >&2
  exit 1
fi

cp -a "${OPS_DIR}/compose" "${DEST_DIR}"
rm -rf "${OPS_DIR}"

# Record the exact ops commit used for this image (audit / QA).
install -d -m 0755 /var/lib/digitalocean
printf '%s\n' "${OPS_REF}" >/var/lib/digitalocean/temporal-ops.ref
chmod 644 /var/lib/digitalocean/temporal-ops.ref

echo "temporal: cloned compose from ${OPS_REF} (TEMPORAL_VERSION=${TEMPORAL_VERSION})"
