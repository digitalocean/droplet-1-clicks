#!/bin/bash
# Fail the Packer build if Apache config is owned by www-data (MP-9241 / VULN-6174).
# /etc/apache2/envvars is sourced as root by apache2ctl; www-data must not own it.
set -euo pipefail

ENVVARS=/etc/apache2/envvars

if [ ! -e "$ENVVARS" ]; then
  echo "regression: missing ${ENVVARS}" >&2
  exit 1
fi

owner=$(stat -c '%U' "$ENVVARS")
if [ "$owner" != "root" ]; then
  echo "regression: ${ENVVARS} owned by ${owner}, expected root" >&2
  exit 1
fi

apache_owner=$(stat -c '%U' /etc/apache2)
if [ "$apache_owner" = "www-data" ]; then
  echo "regression: /etc/apache2 owned by www-data (privilege escalation risk)" >&2
  exit 1
fi

log_owner=$(stat -c '%U' /var/log/apache2)
if [ "$log_owner" = "www-data" ]; then
  echo "regression: /var/log/apache2 owned by www-data (privilege escalation risk)" >&2
  exit 1
fi

echo "apache ownership regression checks ok"
