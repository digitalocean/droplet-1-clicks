#!/bin/bash
#
# WordPress + phpMyAdmin domain configuration script
#
# This script will configure Caddy with a custom domain
# and obtain a Let's Encrypt SSL certificate

set -euo pipefail

echo "================================================================"
echo "WordPress + phpMyAdmin Domain Setup"
echo "================================================================"
echo ""
echo "This script will configure your WordPress site and phpMyAdmin with a"
echo "custom domain and obtain a Let's Encrypt SSL certificate."
echo ""
echo "⚠️  IMPORTANT: Your domain must already be pointed to this server's IP"
echo ""

# Get current IP
current_ip=$(hostname -I | awk '{print$1}')
echo "This server's IP address: $current_ip"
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
  printf '%s' "$1" | grep -Eq '^[0-9]+\.[0-9]+\.[0-9]+\.[0-9]+$'
}

is_ipv6() {
  printf '%s' "$1" | grep -Eq ':' && printf '%s' "$1" | grep -Eq '^[0-9A-Fa-f:]+$'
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
  if is_ipv4 "$candidate" || is_ipv6 "$candidate"; then
    return 0
  fi
  if ! printf '%s' "$candidate" | grep -Eq '^[A-Za-z0-9]([A-Za-z0-9.-]*[A-Za-z0-9])?$'; then
    echo "Invalid domain. Use a hostname like blog.example.com or an IP address."
    return 1
  fi
  if ! printf '%s' "$candidate" | grep -Eq '\.'; then
    echo "Enter a fully qualified domain name (e.g. blog.example.com) or an IP address."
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
  echo "WordPress URLs were not changed."
  echo "Confirm DNS or IP is correct, then check logs and retry:"
  echo "  journalctl -u caddy -n 50 --no-pager"
  echo "  /root/wp_setup_domain.sh"
  echo ""
  return 1
}

# Prompt for domain
while true; do
  read -p "Enter your domain name (e.g., blog.example.com or this Droplet's IP): " domain
  if validate_domain "$domain"; then
    break
  fi
done

# Prompt for email (optional)
while true; do
  read -p "Enter your email for Let's Encrypt notifications (optional): " email
  if [ -z "$email" ] || validate_le_email "$email"; then
    break
  fi
done

echo ""
echo "Configuring Caddy for domain: $domain"
echo "----------------------------------------"

CADDY_BACKUP=/etc/caddy/Caddyfile.domain-setup.bak
cp -a /etc/caddy/Caddyfile "$CADDY_BACKUP"

caddy_site="$(site_host_for "$domain")"
site_url="https://${caddy_site}"

# Hostnames use the domain template; IPs use the shortlived IP template.
if is_ipv4 "$domain" || is_ipv6 "$domain"; then
  cp /etc/caddy/Caddyfile.ip /etc/caddy/Caddyfile
  sed -i "s|PLACEHOLDER_IP|${caddy_site}|g" /etc/caddy/Caddyfile
else
  cp /etc/caddy/Caddyfile.domain /etc/caddy/Caddyfile
  sed -i "s|PLACEHOLDER_DOMAIN|${caddy_site}|g" /etc/caddy/Caddyfile
fi
if [ -n "$email" ]; then
  sed -i "s|PLACEHOLDER_EMAIL|${email}|g" /etc/caddy/Caddyfile
else
  # Remove global options block when no email was provided
  sed -i '/^{$/,/^}$/d' /etc/caddy/Caddyfile
fi

# Reload Caddy
systemctl reload caddy
sleep 3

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
  echo "WordPress site URL was left unchanged."
  echo "Confirm DNS or IP is correct, then rerun: /root/wp_setup_domain.sh"
  echo ""
  exit 1
fi
rm -f "$CADDY_BACKUP"

# Update WordPress URLs only after HTTPS is confirmed
echo "Updating WordPress URLs..."
wp --allow-root --path="/var/www/html" option update home "$site_url" 2>/dev/null
wp --allow-root --path="/var/www/html" option update siteurl "$site_url" 2>/dev/null
echo "✓ WordPress URLs updated"
echo ""

echo "================================================================"
echo "🎉 Domain Setup Complete!"
echo "================================================================"
echo ""
echo "Your WordPress site is now accessible at:"
echo ""
echo "    👉  $site_url"
echo ""
echo "Admin panel: $site_url/wp-admin"
echo "phpMyAdmin:  $site_url/phpmyadmin"
echo ""
echo "================================================================"
echo ""
echo "📝 Notes:"
echo ""
if is_ipv4 "$domain" || is_ipv6 "$domain"; then
  echo "• SSL certificate: Short-lived Let's Encrypt (auto-renew every ~6 days)"
else
  echo "• SSL certificate: Standard Let's Encrypt (90-day validity)"
  echo "• Previous IP access: Still works but redirects to domain"
fi
echo "• Auto-renewal: Caddy handles this automatically"
echo ""
echo "================================================================"
echo ""
