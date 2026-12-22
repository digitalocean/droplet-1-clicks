#!/bin/bash

set -e

APP_VERSION="${application_version:-latest}"

# SSH-only UFW. DOCKER-USER so published container ports honor UFW (MP-9247 / MP-9284).
# No public app ports; do not open Docker API ports 2375/2376.
# Extra -p / compose ports: need: ufw route allow proto tcp from any to any port <container-port>
# (or bind 127.0.0.1). Install DOCKER-USER after reset so after.rules is not wiped.
ufw --force reset
ufw default deny incoming
ufw default allow outgoing

if [ -x /var/lib/digitalocean/install-ufw-docker-user.sh ]; then
  /var/lib/digitalocean/install-ufw-docker-user.sh
elif [ -f /var/lib/digitalocean/install-ufw-docker-user.sh ]; then
  sh /var/lib/digitalocean/install-ufw-docker-user.sh
else
  echo "ERROR: missing /var/lib/digitalocean/install-ufw-docker-user.sh" >&2
  exit 1
fi

ufw limit ssh
ufw --force enable
ufw reload
echo "Firewall configured successfully."

echo "Installing Codex CLI..."
curl -fsSL https://chatgpt.com/codex/install.sh | sh

CODEX_BIN="/root/.local/bin/codex"
if [ -x "$CODEX_BIN" ]; then
    ln -sf "$CODEX_BIN" /usr/local/bin/codex
    echo "Codex CLI installed successfully: $(codex --version 2>/dev/null || echo 'version check skipped')"
else
    echo "Error: Codex CLI installation failed"
    exit 1
fi

systemctl enable docker
systemctl start docker

mkdir -p /root/workspace

sed -i "s|TAG=.*|TAG=${APP_VERSION}|g" /opt/codex-universal/codex-universal.env

chmod 600 /opt/codex-universal/codex-universal.env
chmod +x /opt/codex-universal/entrypoint-wrapper.sh
chmod +x /opt/codex-universal/validate-codex-universal-env.sh
chmod +x /opt/codex-universal/shell-codex-universal.sh
chmod +x /opt/codex-universal/start-codex-universal.sh
chmod +x /opt/codex-universal/stop-codex-universal.sh
chmod +x /opt/codex-universal/restart-codex-universal.sh
chmod +x /opt/codex-universal/update-codex-universal.sh
chmod +x /opt/codex-universal/status-codex-universal.sh
chmod +x /opt/codex-universal/codex-universal-version.sh
chmod +x /opt/codex-universal/test-codex-universal.sh
chmod +x /etc/update-motd.d/99-one-click
chmod +x /var/lib/cloud/scripts/per-instance/001_onboot

cp /opt/codex-universal/codex-universal.env /opt/codex-universal/.env
chmod 600 /opt/codex-universal/.env

CODEX_UPSTREAM_DIGEST="sha256:905e512f36460e1be4cfedb30928a8a28299edb0fcd5de7998ceaa72d27fe304"
CODEX_LOCAL_IMAGE="codex-universal-do:cve-2026-12-21"

chmod +x /opt/codex-universal/patch-base-apt.sh
chmod +x /opt/codex-universal/patch-php-cve.sh
chmod +x /opt/codex-universal/patch-node-cve.sh
chmod +x /opt/codex-universal/patch-java-cve.sh
chmod +x /opt/codex-universal/patch-erlang-cve.sh
chmod +x /opt/codex-universal/patch-ruby-cve.sh

echo "Building CVE-patched codex-universal image from pinned upstream digest (apt + PHP rebuild ~60–90 min; Node/Bun/Java/Erlang/Ruby after)..."
docker pull "ghcr.io/openai/codex-universal@${CODEX_UPSTREAM_DIGEST}"
docker build -t "${CODEX_LOCAL_IMAGE}" \
    -f /opt/codex-universal/Dockerfile.cve-patched \
    --build-arg "UPSTREAM_DIGEST=${CODEX_UPSTREAM_DIGEST}" \
    /opt/codex-universal

cd /opt/codex-universal

echo "Pre-warming container: running setup_universal.sh to bake language runtimes into snapshot..."
docker compose up -d

echo "Waiting for setup_universal.sh to complete (this may take several minutes)..."
until docker exec codex-universal ps aux 2>/dev/null | grep -q '[s]leep infinity'; do
    echo "  Still setting up language runtimes..."
    sleep 30
done
echo "Language runtime setup complete."

echo "Verifying Temurin-only Java and default 21.0.13.1 in container (CVE-2026-114938)..."
docker exec codex-universal bash -lc '
set -euo pipefail
if [ -f /mise.toml ]; then
    echo "ERROR: /mise.toml must not exist (overrides global config and breaks CODEX_ENV_JAVA_VERSION)" >&2
    exit 1
fi
mapfile -t java_versions < <(mise ls --installed --json java | jq -r ".[].version")
if [ "${#java_versions[@]}" -eq 0 ]; then
    echo "ERROR: no Java runtimes installed in container" >&2
    exit 1
fi
for ver in "${java_versions[@]}"; do
    case "$ver" in
        temurin-25.0.5.1+2* | temurin-21.0.13.1+2* | temurin-17.0.21.1+2* | temurin-11.0.33.1+1*) ;;
        *)
            echo "ERROR: non-Temurin or unpatched Java still present: ${ver}" >&2
            exit 1
            ;;
    esac
done
default_ver="$(java -version 2>&1 | head -1)"
if ! echo "${default_ver}" | grep -q "21.0.13.1"; then
    echo "ERROR: default java is not 21.0.13.1: ${default_ver}" >&2
    exit 1
fi
echo "Java installs: ${java_versions[*]}"
echo "Default: ${default_ver}"
'

RUBY_MIN_VERSION="3.4.13"
echo "Verifying Ruby ${RUBY_MIN_VERSION}+ baked into container (CVE-2026-132825)..."
docker exec codex-universal bash -lc '
set -euo pipefail
MIN="3.4.13"
version_ge() {
    lower=$(printf "%s\n%s\n" "$1" "$2" | sort -V | sed -n "1p")
    [ "$lower" = "$2" ]
}
actual=$(ruby -e '"'"'print RUBY_VERSION'"'"')
if ! version_ge "${actual}" "${MIN}"; then
    echo "ERROR: Ruby ${actual} is below minimum ${MIN} (CVE-2026-132825)" >&2
    exit 1
fi
echo "Ruby ${actual} meets minimum ${MIN} (baked in image)"
'

ERLANG_MIN_VERSION="27.3.4.21"
echo "Verifying Erlang/OTP ${ERLANG_MIN_VERSION}+ in container (Dec 9 2026 CVE batch)..."
docker exec codex-universal bash -lc '
set -euo pipefail
MIN="27.3.4.21"
version_ge() {
    lower=$(printf "%s\n%s\n" "$1" "$2" | sort -V | sed -n "1p")
    [ "$lower" = "$2" ]
}
actual="$(mise current erlang 2>/dev/null || true)"
if [ -z "${actual}" ]; then
    # Highest installed (sort -V), not jq .[0] — install list order is undefined.
    actual="$(mise ls --installed --json erlang | jq -r ".[].version // empty" | sort -V | tail -1)"
fi
if [ -z "${actual}" ] || ! version_ge "${actual}" "${MIN}"; then
    echo "ERROR: Erlang ${actual:-none} is below minimum ${MIN}" >&2
    exit 1
fi
echo "Erlang ${actual} meets minimum ${MIN}"
'

echo "Verifying container apt floors (USN-8956-1 / USN-8954-1 / USN-8996-1)..."
docker exec codex-universal bash -lc '
set -euo pipefail
assert_pkg_ge() {
  local pkg="$1" min="$2" actual
  actual="$(dpkg-query -W -f='\''${Version}'\'' "${pkg}")"
  if ! dpkg --compare-versions "${actual}" ge "${min}"; then
    echo "ERROR: ${pkg} ${actual} is below minimum ${min}" >&2
    exit 1
  fi
  echo "  OK: ${pkg} ${actual} (>= ${min})"
}
assert_pkg_ge libbrotli1 "1.1.0-2ubuntu0.1"
assert_pkg_ge zlib1g "1:1.3.dfsg-3.1ubuntu2.3"
assert_pkg_ge apt "2.8.4ubuntu0.1"
'

echo "Cleaning package manager caches from container writable layer..."
docker exec codex-universal bash -c '
    rm -rf /root/.cache/pip
    rm -rf /root/.npm/_cacache
    rm -rf /root/.cache/go-build
    rm -rf /root/.cargo/registry/cache
    gem cleanup --silent 2>/dev/null || true
    composer clear-cache 2>/dev/null || true
'

# Stop (not down) to preserve the container's writable layer in the snapshot.
# On first boot, docker compose up restarts this stopped container rather than
# creating a fresh one, so runtimes are already in place.
docker compose stop

# .env is not shipped in the snapshot — 001_onboot recreates it from the template.
# Docker Compose compares env values at up-time: if the user provides no
# CODEX_ENV_* overrides, the recreated .env is identical and the stopped
# container is reused; if overrides differ, Compose correctly recreates it.
rm -f /opt/codex-universal/.env

systemctl enable codex-universal

echo "Codex Universal installation complete. Language runtimes are pre-warmed in the snapshot."
