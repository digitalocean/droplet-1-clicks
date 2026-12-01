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

resolve_init_source() {
  local f
  for f in \
    "/root/.bashrc" \
    "$VAULT_DIR/scripts/012-vault.sh" \
    "$SCRIPT_DIR/012-vault.sh"
  do
    if [ -f "$f" ] && grep -q 'vault operator init' "$f"; then
      printf '%s' "$f"
      return 0
    fi
  done
  echo "regression: missing Vault init source (tried /root/.bashrc and 012-vault.sh)" >&2
  exit 1
}

# Guest (Packer) paths first; repo layout for local runs.
# After 012-vault.sh, init wiring lives in /root/.bashrc on the image.
INIT_SOURCE=$(resolve_init_source)
ONBOOT=$(resolve_file \
  "/var/lib/cloud/scripts/per-instance/001_onboot" \
  "$VAULT_DIR/files/var/lib/cloud/scripts/per-instance/001_onboot")
MOTD=$(resolve_file \
  "/etc/update-motd.d/99-one-click" \
  "$VAULT_DIR/files/etc/update-motd.d/99-one-click")
CONFIG=$(resolve_file \
  "/etc/vault/config.hcl" \
  "$VAULT_DIR/files/etc/vault/config.hcl")

README=""
for candidate in "$VAULT_DIR/READme.md" "$VAULT_DIR/README.md"; do
  if [ -f "$candidate" ]; then
    README=$candidate
    break
  fi
done

# When checking /root/.bashrc on a built image, only the Vault init block is in scope.
init_slice() {
  if grep -q 'vault operator init' "$INIT_SOURCE"; then
    # Prefer the heredoc body from 012-vault.sh; otherwise take the live bashrc block.
    if awk '/^cat >> \/root\/\.bashrc <<'\''EOM'\''$/,/^EOM$/' "$INIT_SOURCE" | grep -q 'vault operator init'; then
      awk '/^cat >> \/root\/\.bashrc <<'\''EOM'\''$/,/^EOM$/' "$INIT_SOURCE"
    else
      awk '
        /HashiCorp Vault is being initialized/ { keep=1 }
        keep { print }
        keep && /Copy them off this Droplet/ { exit }
        keep && /not initialized; port 8200 was not opened/ { exit }
      ' "$INIT_SOURCE"
    fi
  else
    cat "$INIT_SOURCE"
  fi
}

run_regression_checks() {
  if [ -f "$VAULT_DIR/scripts/012-vault.sh" ]; then
    if ! bash -n "$VAULT_DIR/scripts/012-vault.sh"; then
      echo "regression: bash -n failed for $VAULT_DIR/scripts/012-vault.sh" >&2
      return 1
    fi
  elif [ -f "$SCRIPT_DIR/012-vault.sh" ]; then
    if ! bash -n "$SCRIPT_DIR/012-vault.sh"; then
      echo "regression: bash -n failed for $SCRIPT_DIR/012-vault.sh" >&2
      return 1
    fi
  fi
  if ! bash -n "$ONBOOT"; then
    echo "regression: bash -n failed for $ONBOOT" >&2
    return 1
  fi
  if ! sh -n "$MOTD"; then
    echo "regression: sh -n failed for $MOTD" >&2
    return 1
  fi

  local init_text
  init_text=$(init_slice)

  if printf '%s\n' "$init_text" | grep -q '/\.digitalocean_vault_tokens\.txt' \
    || grep -q '/\.digitalocean_vault_tokens\.txt' "$ONBOOT" "$MOTD" "$CONFIG" \
    || { [ -n "$README" ] && grep -q '/\.digitalocean_vault_tokens\.txt' "$README"; }; then
    echo "regression: must not reference /.digitalocean_vault_tokens.txt" >&2
    return 1
  fi

  if ! printf '%s\n' "$init_text" | grep -q 'umask 077'; then
    echo "regression: init block must set umask 077 before writing secrets" >&2
    return 1
  fi
  if ! printf '%s\n' "$init_text" | grep -q '/root/vault-init\.txt'; then
    echo "regression: init block must write secrets to /root/vault-init.txt" >&2
    return 1
  fi
  if ! printf '%s\n' "$init_text" | grep -q 'VAULT_ADDR="https://127.0.0.1:8200"'; then
    echo "regression: init must use https://127.0.0.1:8200" >&2
    return 1
  fi
  if ! printf '%s\n' "$init_text" | grep -q 'VAULT_SKIP_VERIFY=1'; then
    echo "regression: init must set VAULT_SKIP_VERIFY=1 for self-signed TLS" >&2
    return 1
  fi
  if ! printf '%s\n' "$init_text" | grep -q 'json.load(sys.stdin).get("initialized")'; then
    echo "regression: ufw allow 8200 must be gated on vault initialized status" >&2
    return 1
  fi
  if ! printf '%s\n' "$init_text" | grep -q 'wait_for_vault_api'; then
    echo "regression: init block must wait for Vault API before operator init" >&2
    return 1
  fi
  if ! printf '%s\n' "$init_text" | grep -q 'vault_is_initialized'; then
    echo "regression: init block must check vault_is_initialized before opening ufw" >&2
    return 1
  fi
  if ! printf '%s\n' "$init_text" | grep -q 'ufw allow 8200'; then
    echo "regression: successful init path must open ufw allow 8200" >&2
    return 1
  fi
  # ufw allow 8200 must only run after an initialized check succeeds.
  if ! printf '%s\n' "$init_text" | awk '
    /if vault_is_initialized; then/ { saw_check=1 }
    saw_check && /ufw allow 8200/ { found=1 }
    END { exit found ? 0 : 1 }
  '; then
    echo "regression: ufw allow 8200 must follow a vault_is_initialized success check" >&2
    return 1
  fi
  # rm of vault-init.txt is allowed only in the operator-init failure else branch.
  if ! printf '%s\n' "$init_text" | awk '
    /elif vault operator init/ { in_init_if=1; next }
    in_init_if && /^[[:space:]]*else$/ { in_else=1; next }
    in_init_if && /^[[:space:]]*fi$/ { in_init_if=0; in_else=0 }
    /rm -f \/root\/vault-init\.txt/ {
      if (!in_else) bad=1
      saw_rm=1
    }
    END { exit (saw_rm && !bad) ? 0 : 1 }
  '; then
    echo "regression: rm /root/vault-init.txt must exist only in the operator-init failure else branch" >&2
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
  if ! awk '
    /openssl req/ { openssl=NR }
    /systemctl start vault/ { start=NR }
    END { exit (openssl && start && openssl < start) ? 0 : 1 }
  ' "$ONBOOT"; then
    echo "regression: onboot must generate TLS cert before starting vault.service" >&2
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
  if [ -n "$README" ]; then
    if ! grep -q '/root/vault-init.txt' "$README"; then
      echo "regression: README must document /root/vault-init.txt" >&2
      return 1
    fi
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
