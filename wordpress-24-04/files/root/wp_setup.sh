#!/bin/bash
#
# WordPress automatic setup script with IP-based SSL
#
# Configures Caddy (HTTPS) and PHP-FPM with WordPress using a Let's Encrypt
# certificate for the server's public IP.

set -e  # Exit on error

echo "================================================================"
echo "WordPress Automatic Setup"
echo "================================================================"
echo ""
echo "This script will automatically configure your WordPress installation"
echo "with HTTPS using Let's Encrypt SSL certificate for your server's IP."
echo ""

# Enable WordPress on first login
if [[ -d /var/www/wordpress ]]
then
  mv /var/www/html /var/www/html.old 2>/dev/null || true
  mv /var/www/wordpress /var/www/html
fi
chown -Rf www-data:www-data /var/www/html

# if applicable, configure wordpress to use mysql dbaas
if [ -f "/root/.digitalocean_dbaas_credentials" ] && [ "$(sed -n "s/^db_protocol=\"\(.*\)\"$/\1/p" /root/.digitalocean_dbaas_credentials)" = "mysql" ]; then
  # grab all the data from the password file
  username=$(sed -n "s/^db_username=\"\(.*\)\"$/\1/p" /root/.digitalocean_dbaas_credentials)
  password=$(sed -n "s/^db_password=\"\(.*\)\"$/\1/p" /root/.digitalocean_dbaas_credentials)
  host=$(sed -n "s/^db_host=\"\(.*\)\"$/\1/p" /root/.digitalocean_dbaas_credentials)
  port=$(sed -n "s/^db_port=\"\(.*\)\"$/\1/p" /root/.digitalocean_dbaas_credentials)
  database=$(sed -n "s/^db_database=\"\(.*\)\"$/\1/p" /root/.digitalocean_dbaas_credentials)

  # update the wp-config.php with stored credentials
  sed -i "s/'DB_USER', '.*'/'DB_USER', '$username'/g" /var/www/html/wp-config.php;
  sed -i "s/'DB_NAME', '.*'/'DB_NAME', '$database'/g" /var/www/html/wp-config.php;
  sed -i "s/'DB_PASSWORD', '.*'/'DB_PASSWORD', '$password'/g" /var/www/html/wp-config.php;
  sed -i "s/'DB_HOST', '.*'/'DB_HOST', '$host:$port'/g" /var/www/html/wp-config.php;

  # add required SSL flag
  cat >> /var/www/html/wp-config.php <<EOM
/** Connect to MySQL cluster over SSL **/
define( 'MYSQL_CLIENT_FLAGS', MYSQLI_CLIENT_SSL );
EOM

  # wait for db to become available
  echo -e "\nWaiting for your database to become available (this may take a few minutes)"
  while ! mysqladmin ping -h "$host" -P "$port" --silent; do
      printf .
      sleep 2
  done
  echo -e "\nDatabase available!\n"

  # cleanup
  unset username password host port database
  rm -f /root/.digitalocean_dbaas_credentials

  # disable the local MySQL instance
  systemctl stop mysql.service
  systemctl disable mysql.service
fi

echo "Step 1: Detecting server IP address..."
echo "----------------------------------------"

# Get the server's IP address
server_ip=$(hostname -I | awk '{print$1}')

if [ -z "$server_ip" ]; then
  echo "ERROR: Could not automatically detect server IP address."
  echo "Please manually run: /root/wp_setup_domain.sh for domain-based setup"
  exit 1
fi

echo "✓ Detected IP address: $server_ip"
echo ""

echo "Step 2: WordPress Admin Account Setup"
echo "----------------------------------------"

# Admin email is also Caddy's Let's Encrypt contact. Reject reserved
# documentation domains (RFC 2606) that ACME refuses, which otherwise leaves
# HTTPS broken with "tlsv1 alert internal error" and no wizard warning.
function validate_setup_email(){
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

function wait_for_https(){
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

# Show WordPress password requirements before the user types a password:
# https://wordpress.org/documentation/article/password-best-practices/
function show_password_requirements(){
  echo ""
  echo "Admin password requirements (WordPress best practices):"
  echo "  - Minimum length: 20 characters"
  echo "  - Must include uppercase letters (A-Z)"
  echo "  - Must include lowercase letters (a-z)"
  echo "  - Must include at least one digit (0-9)"
  echo "  - Must include at least one special character (e.g. ! \" # \$ % & ' ( ) * + , - . / : ; < = > ? @ [ ] ^ _ { } | ~)"
  echo "  - Backslash (\\) is NOT allowed"
  echo "Reference: https://wordpress.org/documentation/article/password-best-practices/"
  echo ""
}

# Validate against WordPress password best practices:
# https://wordpress.org/documentation/article/password-best-practices/
function validate_wordpress_password(){
  local password="$1"
  local errors=()
  local without_backslash="${password//\\/}"

  if [ "${#password}" -lt 20 ]; then
    errors+=("at least 20 characters")
  fi
  if ! [[ "$password" =~ [a-z] ]]; then
    errors+=("a lowercase letter")
  fi
  if ! [[ "$password" =~ [A-Z] ]]; then
    errors+=("an uppercase letter")
  fi
  if ! [[ "$password" =~ [0-9] ]]; then
    errors+=("a number")
  fi
  # Require punctuation/special characters; WordPress disallows backslash
  if [[ "$password" == *\\* ]]; then
    errors+=("no backslash (\\)")
  fi
  if ! [[ "$without_backslash" =~ [[:punct:]] ]]; then
    errors+=("a special character (e.g. !\"#\$%&'()*+,-./:;<=>?@[]^_{}|~)")
  fi

  if [ "${#errors[@]}" -gt 0 ]; then
    echo "Password does not meet WordPress best practices. It must include:"
    local err
    for err in "${errors[@]}"; do
      echo "  - $err"
    done
    return 1
  fi
  return 0
}

function wordpress_admin_account(){

  while true
  do
    email=""
    read -p "Your Email Address: " email
    if [ -z "$email" ]; then
      echo "Email cannot be empty."
      continue
    fi
    if validate_setup_email "$email"; then
      break
    fi
  done

  while [ -z "$username" ]
  do
    read -p "Admin Username: " username
  done

  while true
  do
    pass=""
    confirm_pass=""
    show_password_requirements
    read -s -p "Admin Password: " pass
    echo ""
    if [ -z "$pass" ]; then
      echo "Password cannot be empty. Please follow the requirements above."
      continue
    fi
    if ! validate_wordpress_password "$pass"; then
      echo "Please try again using the requirements above."
      continue
    fi
    read -s -p "Confirm Admin Password: " confirm_pass
    echo ""
    if [ "$pass" != "$confirm_pass" ]; then
      echo "Passwords do not match. Please try again."
      continue
    fi
    break
  done

  while [ -z "$title" ]
  do
    read -p "Site Title: " title
  done
}

wordpress_admin_account

echo ""
while true
do
    read -p "Is the information correct? [Y/n] " confirmation
    confirmation=${confirmation,,}
    if [[ "${confirmation}" =~ ^(yes|y)$ ]] || [ -z $confirmation ]
    then
      break
    else
      unset email username pass confirm_pass title confirmation
      echo ""
      wordpress_admin_account
      echo ""
    fi
done

echo ""
echo "Step 3: Installing WP-CLI..."
echo "----------------------------------------"
wget -q https://raw.githubusercontent.com/wp-cli/builds/gh-pages/phar/wp-cli.phar -O /usr/bin/wp 2>/dev/null
chmod +x /usr/bin/wp
echo "✓ WP-CLI installed"
echo ""

echo "Step 4: Configuring WordPress..."
echo "----------------------------------------"
wp core install --allow-root --path="/var/www/html" --title="$title" --url="http://$server_ip" --admin_email="$email" --admin_password="$pass" --admin_user="$username" 2>/dev/null
echo "✓ WordPress configured"
echo ""

echo "Step 5: Configuring Caddy with SSL..."
echo "----------------------------------------"
echo "Setting up automatic HTTPS with short-lived certificates for $server_ip"
echo ""

# Create Caddyfile with short-lived certificate configuration
cat > /etc/caddy/Caddyfile <<EOF
# Global options
{
    email $email
}

# HTTP configuration (for setup)
http://$server_ip {
    redir https://{host}{uri} permanent
}

# HTTPS configuration with short-lived certificates
https://$server_ip {
    tls {
        issuer acme {
            dir https://acme-v02.api.letsencrypt.org/directory
            profile shortlived
        }
    }
    
    root * /var/www/html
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

# Reload Caddy
systemctl enable caddy 2>/dev/null
systemctl restart caddy

echo "✓ Caddy configured with automatic HTTPS"
echo ""
https_ok=0
if wait_for_https "https://$server_ip/"; then
  https_ok=1
fi
echo ""

# If ACME failed, stop redirecting HTTP→HTTPS so the site stays usable on HTTP
# while Caddy may still retry TLS in the background.
if [ "$https_ok" -ne 1 ]; then
  cat > /etc/caddy/Caddyfile <<EOF
# Global options
{
    email $email
}

# HTTP site (no redirect — HTTPS cert not confirmed yet)
http://$server_ip {
    root * /var/www/html
    php_fastcgi unix//run/php/php8.3-fpm.sock
    file_server
    encode gzip
    try_files {path} {path}/ /index.php?{query}
    @blocked {
        path */xmlrpc.php
        path */.git/*
        path */wp-config.php
    }
    respond @blocked 403
    @upload_php path_regexp upload_php (?i)/(uploads|media|files|cache)/.*\.(php|php[0-9]+|phtml|phar|phps|pht)$
    respond @upload_php 403
}

# Keep HTTPS block so ACME can still obtain a cert after email/DNS is fixed
https://$server_ip {
    tls {
        issuer acme {
            dir https://acme-v02.api.letsencrypt.org/directory
            profile shortlived
        }
    }
    root * /var/www/html
    php_fastcgi unix//run/php/php8.3-fpm.sock
    file_server
    encode gzip
    try_files {path} {path}/ /index.php?{query}
    @blocked {
        path */xmlrpc.php
        path */.git/*
        path */wp-config.php
    }
    respond @blocked 403
    @upload_php path_regexp upload_php (?i)/(uploads|media|files|cache)/.*\.(php|php[0-9]+|phtml|phar|phps|pht)$
    respond @upload_php 403
}
EOF
  systemctl reload caddy 2>/dev/null || systemctl restart caddy 2>/dev/null || true
  echo "Fell back to HTTP (no HTTPS redirect) until a trusted certificate is issued."
  echo ""
fi

echo "Step 6: Installing security plugins..."
echo "----------------------------------------"
sleep 3

# Only switch WordPress to HTTPS after a trusted cert is confirmed.
# Leaving http:// avoids a broken https:// siteurl when ACME fails.
if [ "$https_ok" -eq 1 ]; then
  wp --allow-root --path="/var/www/html" option update home "https://$server_ip" 2>/dev/null
  wp --allow-root --path="/var/www/html" option update siteurl "https://$server_ip" 2>/dev/null
  site_url="https://$server_ip"
else
  site_url="http://$server_ip"
fi

wp plugin install wp-fail2ban --allow-root --path="/var/www/html" 2>/dev/null
wp plugin activate wp-fail2ban --allow-root --path="/var/www/html" 2>/dev/null
echo "✓ Security plugins installed"
echo ""

chown -Rf www-data:www-data /var/www/
cp /etc/skel/.bashrc /root

echo ""
echo "================================================================"
if [ "$https_ok" -eq 1 ]; then
  echo "🎉 WordPress Installation Complete!"
else
  echo "WordPress installation finished — HTTPS not confirmed yet"
fi
echo "================================================================"
echo ""
echo "Your WordPress site is now accessible at:"
echo ""
echo "    👉  $site_url"
echo ""
echo "Admin login:"
echo "    Username: $username"
echo "    Email: $email"
echo ""
echo "================================================================"
echo ""
echo "📝 Additional Information:"
echo ""
if [ "$https_ok" -eq 1 ]; then
  echo "• SSL: Short-lived certificates (auto-renew every ~6 days)"
else
  echo "• SSL: Trusted certificate not confirmed yet — using HTTP (no HTTPS redirect)"
  echo "• Retry: fix email in /etc/caddy/Caddyfile, then systemctl restart caddy"
  echo "• After HTTPS works: wp option update home https://$server_ip && wp option update siteurl https://$server_ip"
fi
echo "• Web server: Caddy (automatic HTTPS)"
echo "• Add custom domain: /root/wp_setup_domain.sh"
echo "• If HTTPS fails: journalctl -u caddy -n 50 --no-pager"
echo ""
echo "================================================================"
echo ""
