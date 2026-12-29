#!/bin/bash
clear
echo "----------------------------------------------------------------------------"
echo "This script will configure your Discourse installation"
echo "Please be sure you have the following information to proceed:"
echo "  - Admin email address(es) for your Discourse install"
echo "  - Domain/subdomain (or a free discourse.diy subdomain via Discourse ID)"
echo "  - SMTP credentials (optional — skip to use Discourse ID login instead)"
echo ""
echo "Wizard order: admin email(s) → hostname → SMTP (or skip)."
echo "Let's Encrypt is automatic; there is no Maxmind or LE email prompt."
echo ""
echo "After these prompts the Discourse installer will download and install"
echo "Discourse and its requirements. This process takes approximately 10 minutes."
echo "----------------------------------------------------------------------------"
echo "When you are ready to proceed, press Enter"
echo "To cancel setup, press Ctrl+C and this script will be run again on your next login"

read wait
cd /var/discourse

if [ -x /opt/digitalocean_discourse/mitigate-nginx2root.sh ]; then
  /opt/digitalocean_discourse/mitigate-nginx2root.sh
fi

if ./discourse-setup; then
  if [ -x /opt/digitalocean_discourse/verify-container-nginx2root.sh ]; then
    /opt/digitalocean_discourse/verify-container-nginx2root.sh
  fi

  clear
  echo "Discourse is now installed. Open your hostname in a browser to continue."
  echo ""
  echo "If you configured SMTP: complete admin signup for the email you entered."
  echo "If you skipped SMTP: use Login with Discourse ID with that same admin email"
  echo "(no Register button; password login stays off until SMTP is configured)."
  echo ""
  echo "HTTPS in the Discourse container uses HTTP/1.1 only (HTTP/2 disabled) for CVE-2026-123007."
  echo "Port 80 does not accept cleartext HTTP/2 (h2c). Rebuild after template edits:"
  echo "  cd /var/discourse && ./launcher rebuild app"

  cp -f /etc/skel/.bashrc /root/.bashrc
else
  echo ""
  echo "----------------------------------------------------------------------------"
  echo "The setup script failed with the provided Discourse details"
  echo "It will rerun. Please address the above issues"
  echo "----------------------------------------------------------------------------"
  echo "When you are ready to proceed, press Enter"
  echo "To cancel setup, press Ctrl+C and this script will be run again on your next login"
  read wait
fi
