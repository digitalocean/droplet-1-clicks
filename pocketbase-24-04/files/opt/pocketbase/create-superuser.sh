#!/bin/bash
# Interactive first-superuser creation (password is not echoed or put on argv by the user).
set -euo pipefail

if [[ ! -t 0 || ! -t 1 ]]; then
  echo "Run this script from an interactive SSH session:" >&2
  echo "  sudo /opt/pocketbase/create-superuser.sh" >&2
  exit 1
fi

if [[ "$(id -u)" -ne 0 ]]; then
  echo "Run as root: sudo /opt/pocketbase/create-superuser.sh" >&2
  exit 1
fi

PB_BIN=/opt/pocketbase/pocketbase
if [[ ! -x "${PB_BIN}" ]]; then
  echo "PocketBase binary not found at ${PB_BIN}." >&2
  exit 1
fi

echo "Create the PocketBase superuser"
echo

email=""
while [[ -z "${email}" ]]; do
  read -r -p "Email: " email
  if [[ -z "${email}" ]]; then
    echo "Email cannot be empty."
  fi
done

while true; do
  read -r -s -p "Password: " password
  echo
  if [[ -z "${password}" ]]; then
    echo "Password cannot be empty."
    continue
  fi
  if [[ "${#password}" -lt 8 ]]; then
    echo "Password must be at least 8 characters."
    continue
  fi
  read -r -s -p "Confirm password: " confirm
  echo
  if [[ "${password}" != "${confirm}" ]]; then
    echo "Passwords do not match. Try again."
    continue
  fi
  break
done

cd /opt/pocketbase
sudo -u pocketbase "${PB_BIN}" superuser upsert "${email}" "${password}"
unset password confirm

echo
echo "Superuser created. Sign in at: http://$(hostname -I | awk '{print $1}')/_/"
