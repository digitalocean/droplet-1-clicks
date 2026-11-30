#!/bin/bash
# Lightweight checks during image build (Packer). Fails fast if wiring drifts.
# OpenSearch is installed on first boot, so live curl auth probes cannot run here;
# those run in 001_onboot via assert_demo_users_rejected.
set -euo pipefail

: "${application_version:?application_version must be set}"

SCRIPT_DIR=$(cd "$(dirname "$0")" && pwd)
OPENSEARCH_DIR=$(cd "${SCRIPT_DIR}/.." && pwd)

DEFAULT_ONBOOT="/var/lib/cloud/scripts/per-instance/001_onboot"
DEFAULT_MOTD="/etc/update-motd.d/99-one-click"

resolve_file() {
  local primary=$1
  local alt=$2
  if [ -f "$primary" ]; then
    printf '%s' "$primary"
  elif [ -n "$alt" ] && [ -f "$alt" ]; then
    printf '%s' "$alt"
  else
    echo "regression: missing file (expected $primary or $alt)" >&2
    exit 1
  fi
}

ONBOOT=$(resolve_file "$DEFAULT_ONBOOT" "${OPENSEARCH_DIR}/files/var/lib/cloud/scripts/per-instance/001_onboot")
MOTD=$(resolve_file "$DEFAULT_MOTD" "${OPENSEARCH_DIR}/files/etc/update-motd.d/99-one-click")

strip_shell_comments() {
  awk '{ sub(/#.*/, ""); print }' "$1"
}

run_regression_checks() {
  if ! bash -n "$ONBOOT"; then
    echo "regression: bash -n failed for $ONBOOT" >&2
    return 1
  fi
  if ! sh -n "$MOTD"; then
    echo "regression: sh -n failed for $MOTD" >&2
    return 1
  fi

  if ! grep -q 'hash\.sh' "$ONBOOT"; then
    echo "regression: onboot must hash passwords with hash.sh" >&2
    return 1
  fi

  if ! grep -q 'internal_users\.yml' "$ONBOOT"; then
    echo "regression: onboot must rewrite internal_users.yml" >&2
    return 1
  fi

  if ! grep -q 'write_internal_users_yml' "$ONBOOT"; then
    echo "regression: onboot must call write_internal_users_yml before securityadmin" >&2
    return 1
  fi

  if ! grep -q 'assert_demo_users_rejected' "$ONBOOT"; then
    echo "regression: onboot must assert demo users return 401" >&2
    return 1
  fi

  if ! grep -q 'readall:readall' "$ONBOOT"; then
    echo "regression: onboot must probe readall:readall for 401" >&2
    return 1
  fi

  if ! strip_shell_comments "$ONBOOT" | grep -qE 'opensearch\.username:[[:space:]]*"kibanaserver"'; then
    echo "regression: Dashboards must use opensearch.username kibanaserver" >&2
    return 1
  fi

  if strip_shell_comments "$ONBOOT" | grep -qE 'opensearch\.username:[[:space:]]*"admin"'; then
    echo "regression: Dashboards must not use opensearch.username admin" >&2
    return 1
  fi

  if ! grep -q 'dashboards_opensearch_password=' "$ONBOOT"; then
    echo "regression: onboot must store dashboards_opensearch_password" >&2
    return 1
  fi

  if ! grep -q 'wait_for_dashboards' "$ONBOOT"; then
    echo "regression: onboot must wait for Dashboards on :5601" >&2
    return 1
  fi

  if ! grep -q 'start_opensearch_dashboards' "$ONBOOT"; then
    echo "regression: onboot must call start_opensearch_dashboards" >&2
    return 1
  fi

  # Dashboards must start before the auth assert so assert cannot skip :5601.
  local dash_line assert_line
  dash_line="$(grep -n 'start_opensearch_dashboards' "$ONBOOT" | grep -v '^[^:]*:.*()' | tail -n1 | cut -d: -f1 || true)"
  assert_line="$(grep -n 'assert_demo_users_rejected "' "$ONBOOT" | head -n1 | cut -d: -f1 || true)"
  if [ -z "${dash_line}" ] || [ -z "${assert_line}" ]; then
    echo "regression: could not locate start_opensearch_dashboards call or assert_demo_users_rejected call" >&2
    return 1
  fi
  if [ "${dash_line}" -ge "${assert_line}" ]; then
    echo "regression: start_opensearch_dashboards must run before assert_demo_users_rejected" >&2
    return 1
  fi

  # securityadmin must run after the internal_users rewrite.
  local write_line admin_line
  write_line="$(grep -n 'write_internal_users_yml "' "$ONBOOT" | head -n1 | cut -d: -f1 || true)"
  admin_line="$(grep -n 'securityadmin\.sh' "$ONBOOT" | head -n1 | cut -d: -f1 || true)"
  if [ -z "${write_line}" ] || [ -z "${admin_line}" ]; then
    echo "regression: could not locate write_internal_users_yml call or securityadmin.sh" >&2
    return 1
  fi
  if [ "${write_line}" -ge "${admin_line}" ]; then
    echo "regression: write_internal_users_yml must run before securityadmin.sh" >&2
    return 1
  fi

  echo "opensearch-24-04 regression checks ok (image ${application_version})"
  return 0
}

run_regression_checks
exit $?
