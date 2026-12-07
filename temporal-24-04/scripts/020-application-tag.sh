#!/bin/sh

################################
## PART: Write the application tag
##
## vi: syntax=sh expandtab ts=4

build_date=$(date +%Y-%m-%d)
distro="$(lsb_release -s  -i)"
distro_release="$(lsb_release -s  -r)"
distro_codename="$(lsb_release -s -c)"
distro_arch="$(uname -m)"

# Apt-style Temporal: Marketplace version is whatever compose/.env shipped
# from the temporal-server-operations clone (not Packer application_version).
ENV_FILE=/srv/temporal/.env
raw_temporal_version=""
if [ -f "${ENV_FILE}" ]; then
  raw_temporal_version="$(sed -n 's/^TEMPORAL_VERSION=//p' "${ENV_FILE}" | head -1)"
fi
application_version="$(printf '%s\n' "${raw_temporal_version}" | sed 's/^v//')"

if [ -z "${application_version}" ] || [ "${application_version}" = "latest" ]; then
  echo "temporal: cannot tag application.info; missing TEMPORAL_VERSION in ${ENV_FILE}" >&2
  exit 1
fi

temporal_ops_ref=""
if [ -f /var/lib/digitalocean/temporal-ops.ref ]; then
  temporal_ops_ref="$(tr -d '[:space:]' </var/lib/digitalocean/temporal-ops.ref)"
fi

mkdir -p /var/lib/digitalocean

cat >> /var/lib/digitalocean/application.info <<EOM
application_name="${application_name}"
build_date="${build_date}"
distro="${distro}"
distro_release="${distro_release}"
distro_codename="${distro_codename}"
distro_arch="${distro_arch}"
application_version="${application_version}"
temporal_ops_ref="${temporal_ops_ref}"
EOM

printf 'Recorded application_version=%s temporal_ops_ref=%s\n' \
  "${application_version}" "${temporal_ops_ref}"
