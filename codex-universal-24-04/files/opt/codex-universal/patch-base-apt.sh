#!/bin/bash
# Upgrade Ubuntu packages inside the derived codex-universal image so Critical /
# High base CVEs are cleared (host may already be patched; the container was not).
#
# Floors (Ubuntu 24.04 / noble security):
#   - libbrotli1 >= 1.1.0-2ubuntu0.1  (USN-8956-1 / Brotli)
#   - zlib1g     >= 1:1.3.dfsg-3.1ubuntu2.3  (USN-8954-1 / zlib)
#   - apt        >= 2.8.4ubuntu0.1  (USN-8996-1)
#
# Installs those packages to at least the floors, runs a full upgrade for other
# pending updates, then fails closed if any floor is unmet.

set -euo pipefail

export DEBIAN_FRONTEND=noninteractive

BROTLI_MIN="1.1.0-2ubuntu0.1"
ZLIB_MIN="1:1.3.dfsg-3.1ubuntu2.3"
APT_MIN="2.8.4ubuntu0.1"

pkg_ver() {
  dpkg-query -W -f='${Version}' "$1" 2>/dev/null || true
}

assert_pkg_ge() {
  local pkg="$1"
  local min="$2"
  local actual
  actual="$(pkg_ver "${pkg}")"
  if [ -z "${actual}" ]; then
    echo "ERROR: package ${pkg} is not installed" >&2
    exit 1
  fi
  if ! dpkg --compare-versions "${actual}" ge "${min}"; then
    echo "ERROR: ${pkg} ${actual} is below minimum ${min}" >&2
    exit 1
  fi
  echo "  OK: ${pkg} ${actual} (>= ${min})"
}

apt-get update

# Prefer exact security pins when still published; otherwise install/upgrade the
# package names so a newer noble-security revision still satisfies the floors.
if ! apt-get -y -o Dpkg::Options::='--force-confdef' -o Dpkg::Options::='--force-confold' \
    install \
    "libbrotli1=${BROTLI_MIN}" \
    "zlib1g=${ZLIB_MIN}" \
    "apt=${APT_MIN}"; then
  echo "Exact package pins unavailable; installing/upgrading libbrotli1 zlib1g apt by name..."
  apt-get -y -o Dpkg::Options::='--force-confdef' -o Dpkg::Options::='--force-confold' \
    install --only-upgrade libbrotli1 zlib1g apt \
    || apt-get -y -o Dpkg::Options::='--force-confdef' -o Dpkg::Options::='--force-confold' \
      install libbrotli1 zlib1g apt
fi

apt-get -y -o Dpkg::Options::='--force-confdef' -o Dpkg::Options::='--force-confold' upgrade

assert_pkg_ge libbrotli1 "${BROTLI_MIN}"
assert_pkg_ge zlib1g "${ZLIB_MIN}"
assert_pkg_ge apt "${APT_MIN}"

apt-get -qqy clean
rm -rf /var/lib/apt/lists/*

echo "Container apt remediation complete (USN-8956-1 / USN-8954-1 / USN-8996-1 floors met)."
