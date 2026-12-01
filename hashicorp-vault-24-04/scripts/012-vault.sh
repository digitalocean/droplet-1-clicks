#!/bin/bash

set -euo pipefail

export DEBIAN_FRONTEND=noninteractive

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

wget "https://releases.hashicorp.com/vault/${VAULT_VERSION}/vault_${VAULT_VERSION}_linux_amd64.zip"
unzip "vault_${VAULT_VERSION}_linux_amd64.zip"
mv vault /usr/bin
mkdir -p /vault/data
groupadd vault
useradd --system --shell /usr/sbin/nologin --home /vault -g vault vault
chown -R vault:vault /vault
swapoff -a

systemctl disable apport.service
echo "root            hard    core            0" >> /etc/security/limits.conf

cat >> /root/.bashrc <<'EOM'
# generate token and keys (one-shot; removed from .bashrc only after success)
echo "HashiCorp Vault is being initialized"
umask 077
export VAULT_ADDR="https://127.0.0.1:8200"
export VAULT_SKIP_VERIFY=1

vault_is_initialized() {
    vault status -format=json 2>/dev/null | python3 -c 'import sys, json; raise SystemExit(0 if json.load(sys.stdin).get("initialized") else 1)'
}

# Wait until the local HTTPS API responds (sealed/uninitialized => exit 2).
wait_for_vault_api() {
    local i rc
    for i in $(seq 1 30); do
        vault status -format=json >/dev/null 2>&1
        rc=$?
        if [ "$rc" -eq 0 ] || [ "$rc" -eq 2 ]; then
            return 0
        fi
        sleep 2
    done
    return 1
}

if ! wait_for_vault_api; then
    echo "HashiCorp Vault API is not reachable on ${VAULT_ADDR}; port 8200 was not opened." >&2
    echo "Fix Vault, then log in again as root to retry initialization." >&2
else
    if vault_is_initialized; then
        echo "HashiCorp Vault is already initialized"
    elif vault operator init > /root/vault-init.txt; then
        echo "HashiCorp Vault operator init completed"
    else
        rm -f /root/vault-init.txt
        echo "HashiCorp Vault initialization failed; port 8200 was not opened." >&2
        echo "Fix Vault, then log in again as root to retry initialization." >&2
    fi

    if vault_is_initialized; then
        ufw allow 8200
        ufw --force enable
        cp -f /etc/skel/.bashrc /root/.bashrc
        echo "HashiCorp Vault is successfully initialized"
        if [ -f /root/vault-init.txt ]; then
            echo "Unseal keys and root token are in /root/vault-init.txt (mode 600)."
            echo "Copy them off this Droplet and store them securely."
        fi
    else
        echo "HashiCorp Vault is not initialized; port 8200 was not opened." >&2
    fi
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
