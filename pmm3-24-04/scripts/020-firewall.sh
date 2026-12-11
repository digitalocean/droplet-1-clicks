#!/bin/bash
set -e

# DOCKER-USER so published ports honor UFW route rules (MP-9247)
if [ -x /var/lib/digitalocean/install-ufw-docker-user.sh ]; then
  /var/lib/digitalocean/install-ufw-docker-user.sh
elif [ -f /var/lib/digitalocean/install-ufw-docker-user.sh ]; then
  sh /var/lib/digitalocean/install-ufw-docker-user.sh
else
  echo "ERROR: missing /var/lib/digitalocean/install-ufw-docker-user.sh" >&2
  exit 1
fi

# Intended public ports only: get-pmm.sh publishes 443:8443 (host:container).
# Do not open 80 — PMM does not publish HTTP.
echo "Configuring firewall for PMM3..."
ufw default deny incoming
ufw default allow outgoing
ufw allow 443/tcp comment 'PMM3 Web Interface (HTTPS)'
ufw limit ssh/tcp
# Route allow: DOCKER-USER matches the *container* port after DNAT
ufw route allow proto tcp from any to any port 8443 comment 'PMM3 (Docker, host :443)'
ufw --force enable

# Install and configure fail2ban
echo "Configuring fail2ban..."
apt-get install -y fail2ban
cat > /etc/fail2ban/jail.local << EOF
[DEFAULT]
bantime = 3600
findtime = 600
maxretry = 5

[sshd]
enabled = true
EOF

systemctl enable fail2ban
systemctl restart fail2ban

echo "Firewall configuration completed."
