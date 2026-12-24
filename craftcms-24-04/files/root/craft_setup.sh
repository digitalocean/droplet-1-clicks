#!/bin/bash
#
# Craft CMS first-login setup (WordPress wp_setup.sh pattern).
# Creates the admin account via CLI and enables Caddy HTTPS (shortlived IP certs).
# Public web installer is gated until this completes.

set -e

MARKER=/root/.craft_setup_complete

clear_setup_bashrc() {
  sed -i \
    -e '/\/root\/craft_setup\.sh/d' \
    -e '/\/root\/craft_setup_domain\.sh/d' \
    /root/.bashrc 2>/dev/null || true
}

enable_ip_https() {
  local server_ip
  server_ip=$(hostname -I | awk '{print$1}')
  if [ -z "$server_ip" ]; then
    echo "WARNING: Could not detect server IP; HTTPS not configured."
    echo "Run /root/craft_setup_domain.sh after DNS is configured."
    return 1
  fi
  sed -e "s|PLACEHOLDER_EMAIL||g" \
      -e "s|PLACEHOLDER_IP|${server_ip}|g" \
      /etc/caddy/Caddyfile.ip > /etc/caddy/Caddyfile
  sed -i '/email $/d' /etc/caddy/Caddyfile
  systemctl enable caddy
  systemctl restart caddy
}

if [ -f "${MARKER}" ]; then
  clear_setup_bashrc
  exit 0
fi

if php /var/www/craft/craft install/check >/dev/null 2>&1; then
  enable_ip_https || true
  touch "${MARKER}"
  clear_setup_bashrc
  exit 0
fi

echo "================================================================"
echo "Craft CMS Setup"
echo "================================================================"
echo ""
echo "This wizard creates your admin account and enables HTTPS."
echo "The public installer is blocked until setup finishes."
echo ""

server_ip=$(hostname -I | awk '{print$1}')
if [ -z "$server_ip" ]; then
  echo "ERROR: Could not detect server IP."
  echo "Run /root/craft_setup_domain.sh after DNS is configured."
  exit 1
fi

email=""
username=""
pass=""
title=""

# Admin email is also Caddy's Let's Encrypt contact. Reject reserved
# documentation domains (RFC 2606) that ACME refuses, which otherwise leaves
# HTTPS broken with "tlsv1 alert internal error" and no wizard warning.
validate_setup_email() {
  local candidate="$1"
  local domain
  local tld

  if ! printf '%s' "$candidate" | grep -Eq '^[A-Za-z0-9._%+-]+@[A-Za-z0-9.-]+\.[A-Za-z]{2,}$'; then
    echo "Invalid email address. Use a real mailbox (e.g. you@yourdomain.com)."
    return 1
  fi

  domain=$(printf '%s' "$candidate" | awk -F@ '{print tolower($2)}')
  # Exact reserved names and any subdomain (e.g. mail.example.com)
  case "$domain" in
    example.com|example.net|example.org|localhost|invalid|test|*.example.com|*.example.net|*.example.org|*.localhost)
      echo "Email domain '${domain}' is reserved for documentation and is rejected by Let's Encrypt."
      echo "Use a real email address so HTTPS certificates can be issued."
      return 1
      ;;
  esac

  tld=${domain##*.}
  case "$tld" in
    example|test|invalid|localhost)
      echo "Email TLD '.${tld}' is reserved and is rejected by Let's Encrypt."
      echo "Use a real email address so HTTPS certificates can be issued."
      return 1
      ;;
  esac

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
  echo "WARNING: HTTPS certificate not confirmed yet."
  echo "Browsers may show 'tlsv1 alert internal error' until a trusted cert is active."
  echo "Caddy may still finish issuing shortly — recheck the site URL in a minute."
  echo ""
  echo "If it stays broken, check Caddy logs, fix the contact email in /etc/caddy/Caddyfile, and restart:"
  echo "  journalctl -u caddy -n 50 --no-pager"
  echo "  systemctl restart caddy"
  echo ""
  return 1
}

craft_admin_account() {
  while true; do
    email=""
    read -p "Admin Email Address: " email
    if [ -z "$email" ]; then
      echo "Email cannot be empty."
      continue
    fi
    if validate_setup_email "$email"; then
      break
    fi
  done
  while [ -z "$username" ]; do
    read -p "Admin Username: " username
  done
  while [ -z "$pass" ]; do
    read -s -p "Admin Password: " pass
    echo ""
  done
  while [ -z "$title" ]; do
    read -p "Site Name: " title
  done
}

craft_admin_account

echo ""
while true; do
  read -p "Is the information correct? [Y/n] " confirmation
  confirmation=${confirmation:-y}
  confirmation=$(echo "$confirmation" | tr '[:upper:]' '[:lower:]')
  if [[ "${confirmation}" =~ ^(yes|y)$ ]]; then
    break
  else
    email=""
    username=""
    pass=""
    title=""
    echo ""
    craft_admin_account
    echo ""
  fi
done

# Install on HTTP first; switch PRIMARY_SITE_URL to HTTPS only after cert OK.
site_url="http://${server_ip}"

# Keep Craft site URL in sync via env (Craft 5 pattern)
if grep -q '^PRIMARY_SITE_URL=' /var/www/craft/.env 2>/dev/null; then
  sed -i "s|^PRIMARY_SITE_URL=.*|PRIMARY_SITE_URL=\"${site_url}\"|" /var/www/craft/.env
else
  echo "PRIMARY_SITE_URL=\"${site_url}\"" >> /var/www/craft/.env
fi

echo ""
echo "Installing Craft CMS..."
cd /var/www/craft
sudo -u www-data php craft install \
  --interactive=0 \
  --email="${email}" \
  --username="${username}" \
  --password="${pass}" \
  --site-name="${title}" \
  --site-url="${site_url}" \
  --language=en-US

echo "Configuring Caddy with short-lived HTTPS for ${server_ip}..."
sed -e "s|PLACEHOLDER_EMAIL|${email}|g" \
    -e "s|PLACEHOLDER_IP|${server_ip}|g" \
    /etc/caddy/Caddyfile.ip > /etc/caddy/Caddyfile

systemctl enable caddy
systemctl restart caddy

https_ok=0
if wait_for_https "https://${server_ip}/"; then
  https_ok=1
  site_url="https://${server_ip}"
  if grep -q '^PRIMARY_SITE_URL=' /var/www/craft/.env 2>/dev/null; then
    sed -i "s|^PRIMARY_SITE_URL=.*|PRIMARY_SITE_URL=\"${site_url}\"|" /var/www/craft/.env
  else
    echo "PRIMARY_SITE_URL=\"${site_url}\"" >> /var/www/craft/.env
  fi
else
  # Serve over HTTP without redirecting to broken HTTPS; keep HTTPS block for ACME retry.
  cat > /etc/caddy/Caddyfile <<EOF
{
    email ${email}
}

http://${server_ip} {
    root * /var/www/craft/web
    php_fastcgi unix//run/php/php8.3-fpm.sock
    file_server
    encode gzip
    try_files {path} {path}/ /index.php?{query}
    @blocked {
        path */.env
        path */.git/*
        path */composer.json
        path */composer.lock
        path */config/*
        path */storage/*
        path */vendor/*
    }
    respond @blocked 403
    header X-DO-MARKETPLACE "craftcms"
}

https://${server_ip} {
    tls {
        issuer acme {
            dir https://acme-v02.api.letsencrypt.org/directory
            profile shortlived
        }
    }
    root * /var/www/craft/web
    php_fastcgi unix//run/php/php8.3-fpm.sock
    file_server
    encode gzip
    try_files {path} {path}/ /index.php?{query}
    @blocked {
        path */.env
        path */.git/*
        path */composer.json
        path */composer.lock
        path */config/*
        path */storage/*
        path */vendor/*
    }
    respond @blocked 403
    header X-DO-MARKETPLACE "craftcms"
}
EOF
  sed -i '/email $/d' /etc/caddy/Caddyfile
  systemctl reload caddy 2>/dev/null || systemctl restart caddy 2>/dev/null || true
  echo "Fell back to HTTP (no HTTPS redirect) until a trusted certificate is issued."
fi

sudo -u www-data php craft clear-caches/all --interactive=0 >/dev/null 2>&1 || true

chown -R www-data:www-data /var/www/craft
chmod 640 /var/www/craft/.env
touch "${MARKER}"
clear_setup_bashrc

echo ""
echo "================================================================"
if [ "$https_ok" -eq 1 ]; then
  echo "Craft CMS is ready!"
else
  echo "Craft CMS setup finished — HTTPS not confirmed yet"
fi
echo "================================================================"
echo ""
echo "  Front-end:      ${site_url}"
echo "  Control Panel:  ${site_url}/admin"
echo ""
echo "  Add a custom domain: /root/craft_setup_domain.sh"
echo "  Manage services:     /opt/restart-craft.sh"
echo "  Status:              /opt/status-craft.sh"
echo "  If HTTPS fails:      journalctl -u caddy -n 50 --no-pager"
if [ "$https_ok" -ne 1 ]; then
  echo "  Site URL left on HTTP (no HTTPS redirect) until TLS works."
  echo "  Retry TLS:          fix email in /etc/caddy/Caddyfile, then systemctl restart caddy"
fi
echo ""
echo "================================================================"
echo ""
