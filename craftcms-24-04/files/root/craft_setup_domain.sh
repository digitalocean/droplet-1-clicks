#!/bin/bash
#
# Craft CMS domain configuration (WordPress wp_setup_domain.sh pattern).

set -euo pipefail

if [ ! -f /root/.craft_setup_complete ]; then
  echo "ERROR: Finish first-login Craft setup before configuring a domain."
  echo "Run: /root/craft_setup.sh"
  echo "Until then, the public installer stays blocked (setup-pending)."
  exit 1
fi

echo "================================================================"
echo "Craft CMS Domain Setup"
echo "================================================================"
echo ""
echo "Configure Caddy with a DNS hostname or this Droplet's IP and"
echo "short-lived Let's Encrypt TLS."
echo "IMPORTANT: For a hostname, the DNS A/AAAA record must already point here."
echo ""

current_ip=$(hostname -I | awk '{print$1}')
echo "This server's IP address: ${current_ip}"
echo ""

# Optional Let's Encrypt contact email — reject reserved docs domains that ACME refuses.
validate_le_email() {
  local candidate="$1"
  local domain_part
  local tld

  if ! printf '%s' "$candidate" | grep -Eq '^[A-Za-z0-9._%+-]+@[A-Za-z0-9.-]+\.[A-Za-z]{2,}$'; then
    echo "Invalid email address. Leave blank to skip, or use a real mailbox."
    return 1
  fi

  domain_part=$(printf '%s' "$candidate" | awk -F@ '{print tolower($2)}')
  # Exact reserved names and any subdomain (e.g. mail.example.com)
  case "$domain_part" in
    example.com|example.net|example.org|localhost|invalid|test|*.example.com|*.example.net|*.example.org|*.localhost)
      echo "Email domain '${domain_part}' is reserved and is rejected by Let's Encrypt."
      return 1
      ;;
  esac

  tld=${domain_part##*.}
  case "$tld" in
    example|test|invalid|localhost)
      echo "Email TLD '.${tld}' is reserved and is rejected by Let's Encrypt."
      return 1
      ;;
  esac

  return 0
}

is_ipv4() {
  local ip="$1"
  local o1 o2 o3 o4 extra n

  [[ "$ip" =~ ^[0-9]{1,3}(\.[0-9]{1,3}){3}$ ]] || return 1
  IFS=. read -r o1 o2 o3 o4 extra <<< "$ip"
  [[ -z "${extra:-}" ]] || return 1
  for n in "$o1" "$o2" "$o3" "$o4"; do
    [[ "$n" =~ ^[0-9]+$ ]] || return 1
    ((10#$n <= 255)) || return 1
  done
  return 0
}

is_ipv6() {
  local ip="$1"
  local part
  local count=0
  local IFS=':'
  local -a parts

  [[ -n "$ip" && "$ip" == *:* && "$ip" =~ ^[0-9A-Fa-f:]+$ ]] || return 1
  # At most one "::" compression
  if [[ "$ip" == *::* ]]; then
    [[ "${ip#*::}" != *::* ]] || return 1
  fi
  read -r -a parts <<< "$ip"
  for part in "${parts[@]}"; do
    [[ -z "$part" ]] && continue
    [[ "$part" =~ ^[0-9A-Fa-f]{1,4}$ ]] || return 1
    count=$((count + 1))
  done
  if [[ "$ip" == *::* ]]; then
    ((count <= 7)) || return 1
  else
    ((count == 8)) || return 1
  fi
  return 0
}

# Host form for URLs / curl (IPv6 needs brackets).
site_host_for() {
  local candidate="$1"
  if is_ipv6 "$candidate"; then
    printf '[%s]' "$candidate"
  else
    printf '%s' "$candidate"
  fi
}

validate_domain() {
  local candidate="$1"

  if [ -z "$candidate" ]; then
    echo "Domain cannot be empty."
    return 1
  fi
  # Numeric dotted names must be valid IPv4 (reject 999.999.999.999 / 1.2.3 as hostnames).
  if [[ "$candidate" =~ ^[0-9.]+$ ]]; then
    if is_ipv4 "$candidate"; then
      return 0
    fi
    echo "Invalid IPv4 address: ${candidate}"
    return 1
  fi
  if [[ "$candidate" == *:* ]]; then
    if is_ipv6 "$candidate"; then
      return 0
    fi
    echo "Invalid IPv6 address: ${candidate}"
    return 1
  fi
  if ! printf '%s' "$candidate" | grep -Eq '^[A-Za-z0-9]([A-Za-z0-9.-]*[A-Za-z0-9])?$'; then
    echo "Invalid domain. Use a hostname like cms.example.com or an IP address."
    return 1
  fi
  if ! printf '%s' "$candidate" | grep -Eq '\.'; then
    echo "Enter a fully qualified domain name (e.g. cms.example.com) or an IP address."
    return 1
  fi
  return 0
}

wait_for_https() {
  local url="$1"
  local tls_ok=false
  local verify

  echo "Waiting for Let's Encrypt certificate (this can take up to about 2 minutes)..."
  local _
  for _ in $(seq 1 60); do
    # ssl_verify_result=0 means a trusted cert was negotiated. Do not require
    # HTTP 200 — app errors must not look like Let's Encrypt failure.
    verify=$(curl -sS --max-time 5 -o /dev/null -w '%{ssl_verify_result}' "$url" 2>/dev/null) || verify=""
    if [ "$verify" = "0" ]; then
      tls_ok=true
      break
    fi
    sleep 2
  done

  if [ "$tls_ok" = true ]; then
    echo "✓ HTTPS certificate issued"
    return 0
  fi

  echo ""
  echo "ERROR: HTTPS certificate was not issued."
  echo "Browsers may show 'tlsv1 alert internal error' until DNS and ACME succeed."
  echo "Craft site URL was not changed."
  echo "Confirm DNS or IP is correct, then check logs and retry:"
  echo "  journalctl -u caddy -n 50 --no-pager"
  echo "  /root/craft_setup_domain.sh"
  echo ""
  return 1
}

while true; do
  read -p "Enter your domain name (e.g., blog.example.com or example.com): " domain
  if validate_domain "$domain"; then
    break
  fi
done

while true; do
  read -p "Enter your email for Let's Encrypt notifications (optional): " email
  if [ -z "$email" ] || validate_le_email "$email"; then
    break
  fi
done

echo ""
echo "Configuring Caddy for domain: ${domain}"

CADDY_BACKUP=/etc/caddy/Caddyfile.domain-setup.bak
cp -a /etc/caddy/Caddyfile "$CADDY_BACKUP"

caddy_site="$(site_host_for "${domain}")"
sed -e "s|PLACEHOLDER_DOMAIN|${caddy_site}|g" \
    -e "s|PLACEHOLDER_EMAIL|${email}|g" \
    /etc/caddy/Caddyfile.domain > /etc/caddy/Caddyfile

# Drop empty email line if user skipped email
if [ -z "$email" ]; then
  sed -i '/email $/d' /etc/caddy/Caddyfile
fi

systemctl reload caddy
sleep 3

site_url="https://$(site_host_for "${domain}")"

echo "Caddyfile updated; waiting for certificate before finishing setup..."
echo ""
if ! wait_for_https "${site_url}/"; then
  echo "================================================================"
  echo "Domain setup FAILED — HTTPS certificate not issued"
  echo "================================================================"
  echo ""
  if [ -f "$CADDY_BACKUP" ]; then
    mv "$CADDY_BACKUP" /etc/caddy/Caddyfile
    systemctl reload caddy 2>/dev/null || systemctl restart caddy 2>/dev/null || true
    echo "Restored previous Caddy configuration."
  fi
  echo "Craft PRIMARY_SITE_URL was left unchanged."
  echo "Confirm DNS or IP is correct, then rerun: /root/craft_setup_domain.sh"
  echo ""
  exit 1
fi
rm -f "$CADDY_BACKUP"

# Update Craft primary site URL only after HTTPS is confirmed
if [ -f /var/www/craft/.env ]; then
  if grep -q '^PRIMARY_SITE_URL=' /var/www/craft/.env; then
    sed -i "s|^PRIMARY_SITE_URL=.*|PRIMARY_SITE_URL=\"${site_url}\"|" /var/www/craft/.env
  else
    echo "PRIMARY_SITE_URL=\"${site_url}\"" >> /var/www/craft/.env
  fi
  chmod 640 /var/www/craft/.env
  chown www-data:www-data /var/www/craft/.env
fi

cd /var/www/craft
sudo -u www-data php craft clear-caches/all --interactive=0 >/dev/null 2>&1 || true
sudo -u www-data php craft project-config/apply --interactive=0 >/dev/null 2>&1 || true

echo ""
echo "================================================================"
echo "Domain setup complete"
echo "================================================================"
echo ""
echo "  Site:           ${site_url}"
echo "  Control Panel:  ${site_url}/admin"
echo "  PRIMARY_SITE_URL updated in /var/www/craft/.env"
echo ""
echo "================================================================"
echo ""
