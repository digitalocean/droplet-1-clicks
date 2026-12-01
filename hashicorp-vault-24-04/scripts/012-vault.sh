#!/bin/bash

set -euo pipefail

export DEBIAN_FRONTEND=noninteractive

# HashiCorp Security release-signing key fingerprint (https://www.hashicorp.com/trust/security)
HASHICORP_PGP_FPR="C874011F0AB405110D02105534365D9472D7468F"
HASHICORP_PGP_KEY="/var/lib/digitalocean/hashicorp-pgp-key.asc"

resolve_latest_vault_version() {
    curl -fsS https://api.releases.hashicorp.com/v1/releases/vault/latest | \
        python3 -c "import sys, json; print(json.load(sys.stdin)['version'])"
}

VAULT_REQUESTED_VERSION="${application_version:-latest}"
if [ "$VAULT_REQUESTED_VERSION" = "latest" ]; then
    VAULT_VERSION="$(resolve_latest_vault_version)"
    if [ -z "$VAULT_VERSION" ]; then
        echo "Unable to resolve latest Vault version from HashiCorp Releases API." >&2
        exit 1
    fi
    echo "Resolved latest Vault version: ${VAULT_VERSION}"
else
    VAULT_VERSION="$VAULT_REQUESTED_VERSION"
fi

VAULT_ZIP="vault_${VAULT_VERSION}_linux_amd64.zip"
VAULT_SUMS="vault_${VAULT_VERSION}_SHA256SUMS"
VAULT_SUMS_SIG="${VAULT_SUMS}.sig"
wget "https://releases.hashicorp.com/vault/${VAULT_VERSION}/${VAULT_ZIP}"
wget "https://releases.hashicorp.com/vault/${VAULT_VERSION}/${VAULT_SUMS}"
wget "https://releases.hashicorp.com/vault/${VAULT_VERSION}/${VAULT_SUMS_SIG}"

GNUPGHOME="$(mktemp -d)"
export GNUPGHOME
chmod 700 "${GNUPGHOME}"
if [ ! -f "${HASHICORP_PGP_KEY}" ]; then
    echo "Missing vendored HashiCorp PGP key at ${HASHICORP_PGP_KEY}" >&2
    exit 1
fi
gpg --import "${HASHICORP_PGP_KEY}"
IMPORTED_FPR="$(gpg --with-colons --fingerprint | awk -F: '/^fpr:/ {print $10; exit}')"
if [ "${IMPORTED_FPR}" != "${HASHICORP_PGP_FPR}" ]; then
    echo "HashiCorp PGP fingerprint mismatch: got ${IMPORTED_FPR}, expected ${HASHICORP_PGP_FPR}" >&2
    exit 1
fi
gpg --verify "${VAULT_SUMS_SIG}" "${VAULT_SUMS}"
grep " ${VAULT_ZIP}\$" "${VAULT_SUMS}" | sha256sum -c -
rm -rf "${GNUPGHOME}"
unset GNUPGHOME

unzip "${VAULT_ZIP}"
mv vault /usr/bin
rm -f "${VAULT_ZIP}" "${VAULT_SUMS}" "${VAULT_SUMS_SIG}"
mkdir -p /vault/data
groupadd vault
useradd --system --shell /usr/sbin/nologin --home /vault -g vault vault
chown -R vault:vault /vault
swapoff -a

systemctl disable apport.service
echo "root            hard    core            0" >> /etc/security/limits.conf

chmod 755 /var/lib/digitalocean/vault-marketplace-init.sh

# Retry path if first-boot onboot init failed; removed after successful init.
cat >> /root/.bashrc <<'EOM'
# Retry Vault marketplace init if first boot did not complete it.
if [ -x /var/lib/digitalocean/vault-marketplace-init.sh ] \
    && [ ! -f /var/lib/digitalocean/vault-initialized ]; then
    if ! /var/lib/digitalocean/vault-marketplace-init.sh; then
        echo "HashiCorp Vault marketplace init retry failed; check journalctl -u vault and re-run /var/lib/digitalocean/vault-marketplace-init.sh" >&2
    fi
fi
if [ -f /root/vault-init.txt ] && [ -f /var/lib/digitalocean/vault-initialized ]; then
    echo "HashiCorp Vault unseal keys/root token: /root/vault-init.txt (mode 600)."
    echo "Copy them off this Droplet and store them securely."
    cp -f /etc/skel/.bashrc /root/.bashrc
fi
EOM

ufw limit ssh
ufw --force enable

build_date=$(date +%Y-%m-%d)
distro="$(lsb_release -s -i)"
distro_release="$(lsb_release -s -r)"
distro_codename="$(lsb_release -s -c)"
distro_arch="$(uname -m)"
install -d -m 0755 /var/lib/digitalocean
cat > /var/lib/digitalocean/application.info <<EOF
application_name="${application_name:-HashiCorp Vault}"
build_date="${build_date}"
distro="${distro}"
distro_release="${distro_release}"
distro_codename="${distro_codename}"
distro_arch="${distro_arch}"
application_version="${VAULT_VERSION}"
EOF
