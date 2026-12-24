#!/bin/bash
#
# WordPress domain / IP configuration script
#
# Configures Caddy for a DNS hostname (standard Let's Encrypt) or a bare
# Droplet IP (short-lived Let's Encrypt profile). App URLs are updated only
# after HTTPS is confirmed.

set -euo pipefail

echo "================================================================"
echo "WordPress Domain Setup"
echo "================================================================"
echo ""
echo "Configure this site with a DNS hostname or this Droplet's IP and"
echo "obtain a Let's Encrypt certificate (standard for hostnames, short-lived for IPs)."
echo ""
echo "⚠️  IMPORTANT: For a hostname, the DNS A/AAAA record must already point here."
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
  read -p "Enter your domain name (e.g., blog.example.com or example.com): " domain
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

# Create Caddyfile with domain or IP configuration.
# Hostnames use standard LE; bare IPs need the shortlived profile.
if is_ipv4 "$domain" || is_ipv6 "$domain"; then
  tls_block=$'    tls {\n        issuer acme {\n            dir https://acme-v02.api.letsencrypt.org/directory\n            profile shortlived\n        }\n    }\n'
else
  tls_block=""
fi

if [ -n "$email" ]; then
cat > /etc/caddy/Caddyfile <<EOF
{
    email $email
}

# HTTP redirect to HTTPS
http://$caddy_site {
    redir https://{host}{uri} permanent
}

# HTTPS configuration
https://$caddy_site {
$tls_block    root * /var/www/html
    php_fastcgi unix//run/php/php8.3-fpm.sock
    file_server
    
    encode gzip
    
    # WordPress permalinks
    try_files {path} {path}/ /index.php?{query}
    
    # Deny access to sensitive files
    @blocked {
        path */xmlrpc.php
        path */.git/*
        path */wp-config.php
    }
    respond @blocked 403

    # Block PHP execution under upload/content directories (webshells)
    # Separate matcher: path + path_regexp in one block are AND'd, not OR'd
    @upload_php path_regexp upload_php (?i)/(uploads|media|files|cache)/.*\.(php|php[0-9]+|phtml|phar|phps|pht)$
    respond @upload_php 403
}
EOF
else
cat > /etc/caddy/Caddyfile <<EOF
# HTTP redirect to HTTPS
http://$caddy_site {
    redir https://{host}{uri} permanent
}

# HTTPS configuration
https://$caddy_site {
$tls_block    root * /var/www/html
    php_fastcgi unix//run/php/php8.3-fpm.sock
    file_server
    
    encode gzip
    
    # WordPress permalinks
    try_files {path} {path}/ /index.php?{query}
    
    # Deny access to sensitive files
    @blocked {
        path */xmlrpc.php
        path */.git/*
        path */wp-config.php
    }
    respond @blocked 403

    # Block PHP execution under upload/content directories (webshells)
    # Separate matcher: path + path_regexp in one block are AND'd, not OR'd
    @upload_php path_regexp upload_php (?i)/(uploads|media|files|cache)/.*\.(php|php[0-9]+|phtml|phar|phps|pht)$
    respond @upload_php 403
}
EOF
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
