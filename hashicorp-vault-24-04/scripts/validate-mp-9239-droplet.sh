#!/bin/bash
# MP-9239 live-droplet validation
# Run as root AFTER first-boot init completed (Vault initialized).
# Usage:
#   curl -fsSL <raw-url> | bash
#   # or:
#   cat > /tmp/validate-mp-9239.sh <<'EOF'
#   ...paste this file...
#   EOF
#   bash /tmp/validate-mp-9239.sh

set -u

PASS=0
FAIL=0
WARN=0

green() { printf '\033[32m%s\033[0m\n' "$*"; }
red() { printf '\033[31m%s\033[0m\n' "$*"; }
yellow() { printf '\033[33m%s\033[0m\n' "$*"; }

pass() { green "PASS: $*"; PASS=$((PASS + 1)); }
fail() { red "FAIL: $*"; FAIL=$((FAIL + 1)); }
warn() { yellow "WARN: $*"; WARN=$((WARN + 1)); }

need_root() {
  if [ "$(id -u)" -ne 0 ]; then
    fail "run as root"
    exit 1
  fi
}

file_mode() {
  local f=$1
  if stat -c '%a' "$f" >/dev/null 2>&1; then
    stat -c '%a' "$f"
  else
    stat -f '%OLp' "$f"
  fi
}

PUBLIC_IP="$(hostname -I | awk '{print $1}')"
VAULT_INIT="/root/vault-init.txt"
OLD_TOKENS="/.digitalocean_vault_tokens.txt"
CERT="/etc/vault/tls/vault.crt"
KEY="/etc/vault/tls/vault.key"
CONFIG="/etc/vault/config.hcl"
STAMP="/var/lib/digitalocean/vault-initialized"
SSHD_CONFIG="/etc/ssh/sshd_config"

need_root

echo "=== MP-9239 droplet validation ==="
echo "Public IP: ${PUBLIC_IP:-unknown}"
echo

# --- 1. World-readable secrets file must be gone / replaced ---
echo "-- Secrets file permissions --"
if [ -e "$OLD_TOKENS" ]; then
  fail "legacy $OLD_TOKENS still exists (should be removed/replaced)"
  ls -l "$OLD_TOKENS" || true
else
  pass "legacy $OLD_TOKENS is absent"
fi

if [ ! -f "$VAULT_INIT" ]; then
  fail "$VAULT_INIT missing (first-boot init may not have completed)"
else
  mode="$(file_mode "$VAULT_INIT")"
  owner="$(stat -c '%U' "$VAULT_INIT" 2>/dev/null || stat -f '%Su' "$VAULT_INIT")"
  if [ "$mode" = "600" ] && [ "$owner" = "root" ]; then
    pass "$VAULT_INIT mode=${mode} owner=${owner}"
  else
    fail "$VAULT_INIT expected mode 600 owner root, got mode=${mode} owner=${owner}"
  fi

  # Unprivileged users must not be able to read it.
  if sudo -u nobody test -r "$VAULT_INIT" 2>/dev/null; then
    fail "unprivileged user (nobody) can read $VAULT_INIT"
  else
    pass "unprivileged user cannot read $VAULT_INIT"
  fi

  if grep -Eqi 'Unseal Key|Initial Root Token|Recovery Key' "$VAULT_INIT"; then
    pass "$VAULT_INIT contains Vault init material"
  else
    warn "$VAULT_INIT present but does not look like vault operator init output"
  fi
fi

if [ -f "$STAMP" ]; then
  pass "init stamp present: $STAMP"
else
  fail "missing init stamp $STAMP (marketplace finalize did not complete)"
fi

echo
echo "-- SSH ForceCommand --"
if grep -Eq 'ForceCommand.*droplet' "$SSHD_CONFIG" 2>/dev/null; then
  fail "Marketplace SSH ForceCommand still present in $SSHD_CONFIG"
else
  pass "Marketplace SSH ForceCommand is cleared"
fi

# --- 2. TLS enabled (no plain HTTP listener config) ---
echo
echo "-- Vault TLS configuration --"
if [ ! -f "$CONFIG" ]; then
  fail "$CONFIG missing"
else
  if grep -Eq 'tls_disable[[:space:]]*=[[:space:]]*1' "$CONFIG"; then
    fail "$CONFIG still has tls_disable = 1"
  else
    pass "$CONFIG does not disable TLS"
  fi
  if grep -q 'tls_cert_file' "$CONFIG" && grep -q 'tls_key_file' "$CONFIG"; then
    pass "$CONFIG references tls_cert_file and tls_key_file"
  else
    fail "$CONFIG missing tls_cert_file/tls_key_file"
  fi
  if grep -Eq 'api_addr[[:space:]]*=[[:space:]]*"https://' "$CONFIG"; then
    pass "$CONFIG api_addr uses https://"
  else
    fail "$CONFIG api_addr is not https://"
  fi
fi

if [ -f "$CERT" ] && [ -f "$KEY" ]; then
  pass "TLS cert/key exist: $CERT $KEY"
  key_mode="$(file_mode "$KEY")"
  if [ "$key_mode" = "600" ]; then
    pass "TLS key mode=${key_mode}"
  else
    fail "TLS key mode=${key_mode} (expected 600)"
  fi
  if [ -n "$PUBLIC_IP" ] && openssl x509 -in "$CERT" -noout -text 2>/dev/null | grep -q "IP Address:${PUBLIC_IP}"; then
    pass "certificate SAN includes IP:${PUBLIC_IP}"
  else
    warn "could not confirm certificate SAN includes droplet IP"
  fi
else
  fail "TLS cert/key missing under /etc/vault/tls/"
fi

# --- 3. Network: HTTP must fail publicly; HTTPS must answer ---
echo
echo "-- Network / protocol checks --"
if [ -z "$PUBLIC_IP" ]; then
  fail "could not determine PUBLIC_IP"
else
  http_code="$(curl -sS -o /tmp/mp9239-http.body -w '%{http_code}' --connect-timeout 5 "http://${PUBLIC_IP}:8200/v1/sys/health" || true)"
  if [ "$http_code" = "000" ] || [ -z "$http_code" ]; then
    pass "plain HTTP to ${PUBLIC_IP}:8200 did not succeed (code=${http_code:-none})"
  else
    # Vault with TLS often still accepts TCP then fails TLS; treat JSON health over HTTP as fail.
    if grep -q '"initialized"' /tmp/mp9239-http.body 2>/dev/null; then
      fail "plain HTTP returned Vault health JSON (code=${http_code})"
      head -c 200 /tmp/mp9239-http.body || true
      echo
    else
      pass "plain HTTP did not return Vault health JSON (code=${http_code})"
    fi
  fi

  https_code="$(curl -skS -o /tmp/mp9239-https.body -w '%{http_code}' --connect-timeout 5 "https://${PUBLIC_IP}:8200/v1/sys/health" || true)"
  if grep -q '"initialized"' /tmp/mp9239-https.body 2>/dev/null; then
    pass "HTTPS health returned Vault JSON (http_code=${https_code})"
  else
    fail "HTTPS health did not return Vault JSON (http_code=${https_code})"
    head -c 200 /tmp/mp9239-https.body 2>/dev/null || true
    echo
  fi

  # Localhost HTTPS init path used by first-login should work.
  export VAULT_ADDR="https://127.0.0.1:8200"
  export VAULT_SKIP_VERIFY=1
  # Capture Vault's exit code directly (do not wrap in `if`; that would clobber rc).
  # vault status: 0 unsealed, 2 sealed — both mean API is up
  vault status -format=json >/tmp/mp9239-status.json 2>/tmp/mp9239-status.err
  rc=$?
  if [ "$rc" -eq 0 ] || [ "$rc" -eq 2 ]; then
    pass "local vault status over HTTPS works (exit=${rc})"
  else
    fail "local vault status over HTTPS failed (exit=${rc})"
    cat /tmp/mp9239-status.err 2>/dev/null || true
  fi

  if python3 -c 'import json,sys; d=json.load(open("/tmp/mp9239-status.json")); sys.exit(0 if d.get("initialized") else 1)' 2>/dev/null; then
    pass "Vault reports initialized=true"
  else
    fail "Vault is not initialized (first-boot init may not have completed)"
  fi
fi

# --- 4. UFW: 8200 only after init ---
echo
echo "-- Firewall --"
if command -v ufw >/dev/null 2>&1; then
  if ufw status | grep -Eq '8200.*ALLOW'; then
    if python3 -c 'import json,sys; d=json.load(open("/tmp/mp9239-status.json")); sys.exit(0 if d.get("initialized") else 1)' 2>/dev/null; then
      pass "ufw allows 8200 and Vault is initialized"
    else
      fail "ufw allows 8200 but Vault is not initialized"
    fi
  else
    if python3 -c 'import json,sys; d=json.load(open("/tmp/mp9239-status.json")); sys.exit(0 if d.get("initialized") else 1)' 2>/dev/null; then
      fail "Vault is initialized but ufw does not allow 8200"
    else
      pass "ufw does not allow 8200 while Vault is uninitialized"
    fi
  fi
else
  warn "ufw not installed; skipped firewall checks"
fi

# --- 5. Listener bind ---
echo
echo "-- Listener --"
if ss -lntp 2>/dev/null | grep -q ':8200'; then
  ss -lntp | grep ':8200' || true
  if ss -lntp 2>/dev/null | grep ':8200' | grep -q 'vault'; then
    pass "Vault is listening on :8200"
  else
    warn "something is listening on :8200 (confirm it is vault)"
  fi
else
  fail "nothing listening on :8200"
fi

echo
echo "=== Summary: PASS=${PASS} FAIL=${FAIL} WARN=${WARN} ==="
if [ "$FAIL" -gt 0 ]; then
  red "MP-9239 validation FAILED"
  exit 1
fi
green "MP-9239 validation PASSED"
exit 0
