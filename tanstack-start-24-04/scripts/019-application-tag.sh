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
node_version="$(node --version)"
npm_version="$(npm --version)"
pm2_version="$(pm2 -v)"
nginx_version="$(nginx -v 2>&1 | awk -F/ '{print $NF}')"
certbot_version="$(certbot --version 2>&1 | awk '{print $2}')"
tanstack_version="${application_version}"

if [ -f /var/www/app/package.json ]; then
    tanstack_version="$(node -e "const p=require('/var/www/app/package.json'); console.log((p.dependencies&&p.dependencies['@tanstack/react-start'])||process.env.application_version||'')" 2>/dev/null || echo "${application_version}")"
    tanstack_version="${tanstack_version#^}"
    tanstack_version="${tanstack_version#~}"
fi

cat >> /var/lib/digitalocean/application.info <<EOM
application_name="${application_name}"
build_date="${build_date}"
distro="${distro}"
distro_release="${distro_release}"
distro_codename="${distro_codename}"
distro_arch="${distro_arch}"
application_version="${tanstack_version}"
node_version="${node_version}"
npm_version="${npm_version}"
pm2_version="${pm2_version}"
nginx_version="${nginx_version}"
certbot_version="${certbot_version}"
EOM
