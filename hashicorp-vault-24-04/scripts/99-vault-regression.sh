#!/bin/bash
# Lightweight checks during image build (Packer) and local/CI source review.
# Fails fast if MP-9239 hardening wiring drifts.
set -euo pipefail

SCRIPT_DIR=$(cd "$(dirname "$0")" && pwd)
VAULT_DIR=$(cd "$SCRIPT_DIR/.." && pwd)

resolve_file() {
  local f
  for f in "$@"; do
    if [ -n "$f" ] && [ -f "$f" ]; then
      printf '%s' "$f"
      return 0
    fi
  done
  echo "regression: missing file (tried: $*)" >&2
  exit 1
}

# Guest (Packer) paths first; repo layout for local runs.
INIT_SCRIPT=$(resolve_file \
  "/var/lib/digitalocean/vault-marketplace-init.sh" \
  "$VAULT_DIR/files/var/lib/digitalocean/vault-marketplace-init.sh")
ONBOOT=$(resolve_file \
  "/var/lib/cloud/scripts/per-instance/001_onboot" \
  "$VAULT_DIR/files/var/lib/cloud/scripts/per-instance/001_onboot")
MOTD=$(resolve_file \
  "/etc/update-motd.d/99-one-click" \
  "$VAULT_DIR/files/etc/update-motd.d/99-one-click")
CONFIG=$(resolve_file \
  "/etc/vault/config.hcl" \
  "$VAULT_DIR/files/etc/vault/config.hcl")
PGP_KEY=$(resolve_file \
  "/var/lib/digitalocean/hashicorp-pgp-key.asc" \
  "$VAULT_DIR/files/var/lib/digitalocean/hashicorp-pgp-key.asc")

README=""
for candidate in "$VAULT_DIR/READme.md" "$VAULT_DIR/README.md"; do
  if [ -f "$candidate" ]; then
    README=$candidate
    break
  fi
done

run_regression_checks() {
  local install_script=""
  if [ -f "$VAULT_DIR/scripts/012-vault.sh" ]; then
    install_script="$VAULT_DIR/scripts/012-vault.sh"
  elif [ -f "$SCRIPT_DIR/012-vault.sh" ]; then
    install_script="$SCRIPT_DIR/012-vault.sh"
  fi
  if [ -n "$install_script" ]; then
    if ! bash -n "$install_script"; then
      echo "regression: bash -n failed for $install_script" >&2
      return 1
    fi
    if ! grep -q 'sha256sum -c' "$install_script"; then
      echo "regression: 012-vault.sh must verify the Vault zip checksum" >&2
      return 1
    fi
    if ! grep -q 'gpg --verify' "$install_script"; then
      echo "regression: 012-vault.sh must gpg-verify the HashiCorp SHA256SUMS signature" >&2
      return 1
    fi
    if ! grep -q 'C874011F0AB405110D02105534365D9472D7468F' "$install_script"; then
      echo "regression: 012-vault.sh must pin the HashiCorp PGP fingerprint" >&2
      return 1
    fi
    if ! grep -q 'hashicorp-pgp-key.asc' "$install_script"; then
      echo "regression: 012-vault.sh must use the vendored HashiCorp PGP key" >&2
      return 1
    fi
  fi

  if ! bash -n "$INIT_SCRIPT"; then
    echo "regression: bash -n failed for $INIT_SCRIPT" >&2
    return 1
  fi
  if ! bash -n "$ONBOOT"; then
    echo "regression: bash -n failed for $ONBOOT" >&2
    return 1
  fi
  if ! sh -n "$MOTD"; then
    echo "regression: sh -n failed for $MOTD" >&2
    return 1
  fi

  if grep -q '/\.digitalocean_vault_tokens\.txt' "$INIT_SCRIPT" "$ONBOOT" "$MOTD" "$CONFIG" \
    || { [ -n "$README" ] && grep -q '/\.digitalocean_vault_tokens\.txt' "$README"; }; then
    echo "regression: must not reference /.digitalocean_vault_tokens.txt" >&2
    return 1
  fi

  if ! grep -q 'umask 077' "$INIT_SCRIPT"; then
    echo "regression: init script must set umask 077 before writing secrets" >&2
    return 1
  fi
  if ! grep -q '/root/vault-init\.txt' "$INIT_SCRIPT"; then
    echo "regression: init script must write secrets to /root/vault-init.txt" >&2
    return 1
  fi
  if ! grep -q 'VAULT_ADDR="https://127.0.0.1:8200"' "$INIT_SCRIPT"; then
    echo "regression: init must use https://127.0.0.1:8200" >&2
    return 1
  fi
  if ! grep -q 'VAULT_SKIP_VERIFY=1' "$INIT_SCRIPT"; then
    echo "regression: init must set VAULT_SKIP_VERIFY=1 for self-signed TLS" >&2
    return 1
  fi
  if ! grep -q 'json.load(sys.stdin).get("initialized")' "$INIT_SCRIPT"; then
    echo "regression: ufw allow 8200 must be gated on vault initialized status" >&2
    return 1
  fi
  if ! grep -q 'wait_for_vault_api' "$INIT_SCRIPT"; then
    echo "regression: init script must wait for Vault API before operator init" >&2
    return 1
  fi
  if ! grep -q 'vault_is_initialized' "$INIT_SCRIPT"; then
    echo "regression: init script must check vault_is_initialized before opening ufw" >&2
    return 1
  fi
  # Sealed Vault returns status exit 2; must not use a pipefail-sensitive
  # `vault status | python` one-liner or finalize is skipped after operator init.
  if ! awk '
    /vault_is_initialized\(\)/ { in_fn=1 }
    in_fn && /^}/ { in_fn=0 }
    in_fn && /rc=.*-ne 2|rc -ne 2|\$rc\" -ne 2/ { saw=1 }
    in_fn && /-ne 2/ { saw=1 }
    END { exit saw ? 0 : 1 }
  ' "$INIT_SCRIPT"; then
    echo "regression: vault_is_initialized must treat vault status exit 2 (sealed) as success" >&2
    return 1
  fi
  if awk '
    /vault_is_initialized\(\)/ { in_fn=1 }
    in_fn && /^}/ { in_fn=0 }
    in_fn && /vault status[^\n]*\|[^\n]*python/ { bad=1 }
    END { exit bad ? 0 : 1 }
  ' "$INIT_SCRIPT"; then
    echo "regression: vault_is_initialized must not pipe vault status directly to python under pipefail" >&2
    return 1
  fi
  if ! grep -q 'ufw allow 8200' "$INIT_SCRIPT"; then
    echo "regression: successful init path must open ufw allow 8200" >&2
    return 1
  fi
  if ! grep -q 'ensure_ufw_8200' "$INIT_SCRIPT"; then
    echo "regression: init script must define ensure_ufw_8200" >&2
    return 1
  fi
  if ! awk '
    /ensure_ufw_8200\(\)/ { in_fn=1 }
    in_fn && /^}/ { in_fn=0 }
    in_fn && /ufw allow 8200/ { saw_allow=1 }
    in_fn && /8200.*ALLOW/ { saw_verify=1 }
    END { exit (saw_allow && saw_verify) ? 0 : 1 }
  ' "$INIT_SCRIPT"; then
    echo "regression: ensure_ufw_8200 must allow 8200 and verify ALLOW before returning" >&2
    return 1
  fi
  if ! awk '
    /finalize_initialized\(\)/ { in_fn=1 }
    in_fn && /^}/ { in_fn=0 }
    in_fn && /ensure_ufw_8200/ { saw_ensure=1 }
    in_fn && saw_ensure && /touch "\$\{STAMP\}"/ { order_ok=1 }
    /if vault_is_initialized; then/ { saw_check=1 }
    saw_check && /finalize_initialized/ { found=1 }
    END { exit (order_ok && found) ? 0 : 1 }
  ' "$INIT_SCRIPT"; then
    echo "regression: finalize must ensure UFW before touching stamp, after vault_is_initialized" >&2
    return 1
  fi
  if grep -qE 'ufw allow 8200 \|\| true' "$INIT_SCRIPT"; then
    echo "regression: ufw allow 8200 must not be ignored with || true" >&2
    return 1
  fi
  if grep -q 'rm -f /root/vault-init\.txt' "$INIT_SCRIPT" \
    || grep -q 'rm -f "${INIT_FILE}"' "$INIT_SCRIPT"; then
    echo "regression: init script must not rm /root/vault-init.txt (concurrent runs can delete winner keys)" >&2
    return 1
  fi
  if ! grep -q 'flock' "$INIT_SCRIPT"; then
    echo "regression: init script must flock to serialize onboot/bashrc retries" >&2
    return 1
  fi
  if ! grep -q 'finalize_initialized' "$INIT_SCRIPT"; then
    echo "regression: init script must finalize UFW/stamp whenever Vault is initialized" >&2
    return 1
  fi
  if ! awk '
    /systemctl start vault/ { start=NR }
    /vault operator init/ { init=NR }
    END { exit (start && init && start < init) ? 0 : 1 }
  ' "$INIT_SCRIPT"; then
    echo "regression: init script must start vault before vault operator init" >&2
    return 1
  fi
  if ! grep -q 'journalctl -u vault' "$INIT_SCRIPT"; then
    echo "regression: init script must log journalctl on Vault failures" >&2
    return 1
  fi

  if grep -qE 'tls_disable[[:space:]]*=[[:space:]]*1' "$CONFIG"; then
    echo "regression: config.hcl must not disable TLS" >&2
    return 1
  fi
  if ! grep -q 'tls_cert_file.*=.*"/etc/vault/tls/vault.crt"' "$CONFIG"; then
    echo "regression: config.hcl must set tls_cert_file to /etc/vault/tls/vault.crt" >&2
    return 1
  fi
  if ! grep -q 'tls_key_file.*=.*"/etc/vault/tls/vault.key"' "$CONFIG"; then
    echo "regression: config.hcl must set tls_key_file to /etc/vault/tls/vault.key" >&2
    return 1
  fi
  if ! grep -qE 'api_addr[[:space:]]*=[[:space:]]*"https://' "$CONFIG"; then
    echo "regression: config.hcl api_addr must use https://" >&2
    return 1
  fi

  if ! grep -q 'openssl req' "$ONBOOT"; then
    echo "regression: onboot must generate a TLS certificate with openssl" >&2
    return 1
  fi
  if ! grep -q 'subjectAltName=IP:' "$ONBOOT"; then
    echo "regression: onboot cert must include subjectAltName IP" >&2
    return 1
  fi
  if ! grep -q 'unable to determine droplet IPv4' "$ONBOOT"; then
    echo "regression: onboot must fail closed when PUBLIC_IP is empty" >&2
    return 1
  fi
  if ! grep -q 'chmod 600 "${KEY_FILE}"' "$ONBOOT"; then
    echo "regression: onboot must chmod 600 the TLS private key" >&2
    return 1
  fi
  if ! grep -q 'trap unlock_ssh EXIT' "$ONBOOT"; then
    echo "regression: onboot must trap unlock_ssh on EXIT so ForceCommand is always cleared" >&2
    return 1
  fi
  if ! grep -q 'ForceCommand.*droplet' "$ONBOOT"; then
    echo "regression: onboot must clear marketplace SSH ForceCommand" >&2
    return 1
  fi
  # onboot must not leave an uninitialized API up without immediately running init.
  if grep -q 'systemctl start vault' "$ONBOOT"; then
    echo "regression: onboot must not start vault directly (use vault-marketplace-init.sh)" >&2
    return 1
  fi
  if ! grep -q 'vault-marketplace-init.sh' "$ONBOOT"; then
    echo "regression: onboot must invoke vault-marketplace-init.sh" >&2
    return 1
  fi
  if ! awk '
    /openssl req/ { openssl=NR }
    /\$\{INIT_SCRIPT\}/ || /"[^"]*vault-marketplace-init\.sh"/ { init=NR }
    END { exit (openssl && init && openssl < init) ? 0 : 1 }
  ' "$ONBOOT"; then
    echo "regression: onboot must generate TLS cert before marketplace init" >&2
    return 1
  fi

  if ! grep -q '/root/vault-init.txt' "$MOTD"; then
    echo "regression: MOTD must point to /root/vault-init.txt" >&2
    return 1
  fi
  if ! grep -q 'https://' "$MOTD"; then
    echo "regression: MOTD must advertise HTTPS UI URL" >&2
    return 1
  fi
  if ! grep -q '/etc/vault/tls' "$MOTD"; then
    echo "regression: MOTD must document /etc/vault/tls cert paths" >&2
    return 1
  fi
  if [ -n "$README" ]; then
    if ! grep -q '/root/vault-init.txt' "$README"; then
      echo "regression: README must document /root/vault-init.txt" >&2
      return 1
    fi
    if ! grep -q '/etc/vault/tls/vault.crt' "$README"; then
      echo "regression: README must document /etc/vault/tls/vault.crt" >&2
      return 1
    fi
  fi

  if [ ! -s "$PGP_KEY" ]; then
    echo "regression: vendored HashiCorp PGP key missing or empty" >&2
    return 1
  fi
  if ! grep -q 'BEGIN PGP PUBLIC KEY BLOCK' "$PGP_KEY"; then
    echo "regression: vendored HashiCorp PGP key is not an ASCII-armored public key" >&2
    return 1
  fi

  # Behavioral check: under umask 077, a new file is mode 600.
  local tmpfile perm
  tmpfile=$(mktemp /tmp/vault-regression-umask.XXXXXX)
  rm -f "$tmpfile"
  umask 077
  echo test >"$tmpfile"
  if stat -c '%a' "$tmpfile" >/dev/null 2>&1; then
    perm=$(stat -c '%a' "$tmpfile")
  else
    perm=$(stat -f '%OLp' "$tmpfile")
  fi
  rm -f "$tmpfile"
  if [ "$perm" != "600" ]; then
    echo "regression: expected umask 077 to yield 600 file, got ${perm}" >&2
    return 1
  fi

  echo "hashicorp-vault-24-04 regression checks ok"
  return 0
}

run_regression_checks
exit $?
