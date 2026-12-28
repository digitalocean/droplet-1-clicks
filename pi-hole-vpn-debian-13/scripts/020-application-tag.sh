#!/bin/sh

################################
## PART: Write the application tag
##
## Records Marketplace/autoupdate pin (Core) plus FTL/Web bake pins so a future
## autoupdate script and Vendor Portal can grep application.info like Matrix
## (application_version + element_version).
##
## vi: syntax=sh expandtab ts=4

build_date=$(date +%Y-%m-%d)
distro="$(lsb_release -s -i)"
distro_release="$(lsb_release -s -r)"
distro_codename="$(lsb_release -s -c)"
distro_arch="$(uname -m)"

# Prefer Packer env; fall back to sidecar files written by 010.
strip_v() {
  printf '%s' "$1" | sed 's/^v//'
}

core_ver="${application_version:-}"
ftl_ver="${ftl_version:-}"
web_ver="${web_version:-}"

if [ -z "${core_ver}" ] && [ -f /var/lib/digitalocean/pihole-target-version ]; then
  core_ver="$(tr -d '[:space:]' </var/lib/digitalocean/pihole-target-version)"
fi
if [ -z "${ftl_ver}" ] && [ -f /var/lib/digitalocean/pihole-ftl-version ]; then
  ftl_ver="$(tr -d '[:space:]' </var/lib/digitalocean/pihole-ftl-version)"
fi
if [ -z "${web_ver}" ] && [ -f /var/lib/digitalocean/pihole-web-version ]; then
  web_ver="$(tr -d '[:space:]' </var/lib/digitalocean/pihole-web-version)"
fi

core_ver="$(strip_v "${core_ver}")"
ftl_ver="$(strip_v "${ftl_ver}")"
web_ver="$(strip_v "${web_ver}")"

mkdir -p /var/lib/digitalocean

# Truncate if a previous tag run left a partial file (idempotent rebuilds).
: >/var/lib/digitalocean/application.info

cat >> /var/lib/digitalocean/application.info <<EOM
application_name="${application_name}"
build_date="${build_date}"
distro="${distro}"
distro_release="${distro_release}"
distro_codename="${distro_codename}"
distro_arch="${distro_arch}"
application_version="${core_ver}"
ftl_version="${ftl_ver}"
web_version="${web_ver}"
EOM

printf 'Recorded application_version (Core)=%s ftl_version=%s web_version=%s\n' \
  "${core_ver}" "${ftl_ver}" "${web_ver}"
