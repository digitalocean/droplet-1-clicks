#!/bin/bash
# Start Vault and run operator init as root. Called from first-boot onboot
# (primary) and from root's .bashrc (retry). Keeps start+init in one root
# script so the uninitialized API is not left listening for long.
set -euo pipefail

umask 077
export VAULT_ADDR="https://127.0.0.1:8200"
export VAULT_SKIP_VERIFY=1

STAMP="/var/lib/digitalocean/vault-initialized"
INIT_FILE="/root/vault-init.txt"
LOCK_FILE="/var/lib/digitalocean/vault-marketplace-init.lock"
INIT_TMP=""

cleanup_tmp() {
    if [ -n "${INIT_TMP}" ] && [ -f "${INIT_TMP}" ]; then
        rm -f "${INIT_TMP}"
    fi
}
trap cleanup_tmp EXIT

vault_is_initialized() {
    # vault status exits 0 (unsealed) or 2 (sealed). Do not pipe status into
    # python under pipefail: a sealed-but-initialized Vault would skip finalize.
    local out rc=0
    set +e
    out="$(vault status -format=json 2>/dev/null)"
    rc=$?
    set -e
    if [ "$rc" -ne 0 ] && [ "$rc" -ne 2 ]; then
        return 1
    fi
    if [ -z "${out}" ]; then
        return 1
    fi
    printf '%s\n' "${out}" | python3 -c 'import sys, json; raise SystemExit(0 if json.load(sys.stdin).get("initialized") else 1)'
}

wait_for_vault_api() {
    # vault status exits 0 (unsealed) or 2 (sealed) when the API is up.
    # Disable set -e around status so a direct call still retries on other codes
    # instead of aborting the script before rc is checked.
    local i rc
    for i in $(seq 1 30); do
        set +e
        vault status -format=json >/dev/null 2>&1
        rc=$?
        set -e
        if [ "$rc" -eq 0 ] || [ "$rc" -eq 2 ]; then
            return 0
        fi
        sleep 2
    done
    return 1
}

log_vault_failure() {
    systemctl status vault.service --no-pager -l >&2 || true
    journalctl -u vault.service -n 50 --no-pager >&2 || true
}

ensure_ufw_8200() {
    if ! command -v ufw >/dev/null 2>&1; then
        echo "HashiCorp Vault finalize: ufw is required to open port 8200" >&2
        return 1
    fi
    ufw allow 8200
    ufw --force enable
    if ! ufw status | grep -Eq '8200.*ALLOW'; then
        echo "HashiCorp Vault finalize: ufw did not show an ALLOW rule for 8200" >&2
        ufw status verbose >&2 || true
        return 1
    fi
}

finalize_initialized() {
    # Open 8200 before stamping success. Do not stamp if UFW failed — bashrc can retry.
    if ! ensure_ufw_8200; then
        echo "HashiCorp Vault is initialized but port 8200 was not opened; not writing ${STAMP}." >&2
        return 1
    fi
    install -d -m 0755 /var/lib/digitalocean
    touch "${STAMP}"
    chmod 600 "${STAMP}"
    if [ -f /etc/skel/.bashrc ]; then
        cp -f /etc/skel/.bashrc /root/.bashrc || true
    fi
    echo "HashiCorp Vault is successfully initialized"
    if [ -f "${INIT_FILE}" ]; then
        echo "Unseal keys and root token are in ${INIT_FILE} (mode 600)."
        echo "Copy them off this Droplet and store them securely."
    else
        echo "WARNING: ${INIT_FILE} is missing; unseal keys are not on disk." >&2
        echo "If this Vault was just initialized, recover keys from your records or wipe /vault/data and re-run this script." >&2
    fi
}

install -d -m 0755 /var/lib/digitalocean

# Serialize onboot + bashrc retries so a failed concurrent init cannot rm the
# winning vault-init.txt.
exec 9>"${LOCK_FILE}"
if ! flock -w 120 9; then
    echo "HashiCorp Vault marketplace init could not acquire lock ${LOCK_FILE}" >&2
    exit 1
fi

if [ -f "${STAMP}" ] && vault_is_initialized; then
    # Repair UFW if an older image stamped success without opening 8200.
    if command -v ufw >/dev/null 2>&1 && ! ufw status | grep -Eq '8200.*ALLOW'; then
        ensure_ufw_8200 || exit 1
    fi
    exit 0
fi

echo "HashiCorp Vault is being initialized"

if ! systemctl is-active --quiet vault.service; then
    if ! systemctl start vault.service; then
        echo "HashiCorp Vault failed to start:" >&2
        log_vault_failure
        exit 1
    fi
fi

if ! wait_for_vault_api; then
    echo "HashiCorp Vault API is not reachable on ${VAULT_ADDR}; port 8200 was not opened." >&2
    log_vault_failure
    exit 1
fi

if vault_is_initialized; then
    echo "HashiCorp Vault is already initialized"
else
    INIT_TMP="$(mktemp /root/vault-init.txt.XXXXXX)"
    chmod 600 "${INIT_TMP}"
    if vault operator init > "${INIT_TMP}"; then
        mv -f "${INIT_TMP}" "${INIT_FILE}"
        chmod 600 "${INIT_FILE}"
        INIT_TMP=""
        echo "HashiCorp Vault operator init completed"
    else
        rm -f "${INIT_TMP}"
        INIT_TMP=""
        # Do not delete ${INIT_FILE}: another concurrent/previous success may own it.
        if vault_is_initialized; then
            echo "HashiCorp Vault operator init reported failure, but Vault is initialized; finalizing without overwriting keys." >&2
        else
            echo "HashiCorp Vault initialization failed; port 8200 was not opened." >&2
            exit 1
        fi
    fi
fi

if vault_is_initialized; then
    finalize_initialized
    exit $?
fi

echo "HashiCorp Vault is not initialized; port 8200 was not opened." >&2
exit 1
