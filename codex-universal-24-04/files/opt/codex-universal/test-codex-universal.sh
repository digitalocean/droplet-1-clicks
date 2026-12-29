#!/bin/bash
set -euo pipefail

CONTAINER="codex-universal"
ENV_FILE="/opt/codex-universal/.env"
FAILURES=0

pass() { echo "  OK: $*"; }
fail() { echo "  FAIL: $*"; FAILURES=$((FAILURES + 1)); }

echo "=== Codex Universal runtime test ==="
echo ""

echo "[1/5] Host service and container"
if systemctl is-enabled codex-universal >/dev/null 2>&1; then
    pass "codex-universal.service is enabled"
else
    fail "codex-universal.service is not enabled"
fi

if docker ps --format '{{.Names}}' | grep -qx "$CONTAINER"; then
    pass "container $CONTAINER is running"
else
    fail "container $CONTAINER is not running (try: /opt/codex-universal/start-codex-universal.sh)"
fi

if [ -f "$ENV_FILE" ]; then
    pass "env file exists at $ENV_FILE"
else
    fail "missing $ENV_FILE"
fi

if [ -d /root/workspace ]; then
    pass "workspace directory /root/workspace exists"
else
    fail "missing /root/workspace"
fi

echo ""
echo "[2/5] Security checks"
if ufw status 2>/dev/null | grep -q "Status: active"; then
    pass "UFW firewall is active"
else
    fail "UFW firewall is not active"
fi

# ufw limit ssh shows Action LIMIT; ufw allow shows ALLOW
if ufw status 2>/dev/null | grep -qE '22/tcp.*(ALLOW|LIMIT)'; then
    pass "SSH is allowed via UFW (ALLOW or LIMIT)"
else
    fail "SSH allow/limit rule not found in UFW"
fi

if grep -q '^# BEGIN UFW AND DOCKER$' /etc/ufw/after.rules 2>/dev/null; then
    pass "DOCKER-USER rules present in /etc/ufw/after.rules"
else
    fail "DOCKER-USER rules missing from /etc/ufw/after.rules"
fi

if iptables -L DOCKER-USER -n >/dev/null 2>&1; then
    pass "iptables DOCKER-USER chain is loaded"
else
    fail "iptables DOCKER-USER chain is not loaded"
fi

if ufw status 2>/dev/null | grep -qE '2375|2376'; then
    fail "Docker API ports 2375/2376 appear in UFW allows"
else
    pass "Docker API ports 2375/2376 are not opened in UFW"
fi

if command -v codex >/dev/null 2>&1; then
    pass "Codex CLI is installed on the host"
else
    fail "Codex CLI is not installed on the host"
fi

if [ -f "$ENV_FILE" ]; then
    ENV_PERMS="$(stat -c '%a' "$ENV_FILE")"
    if [ "$ENV_PERMS" = "600" ]; then
        pass ".env permissions are 600"
    else
        fail ".env permissions are ${ENV_PERMS} (expected 600)"
    fi
fi

if docker ps --format '{{.Names}}' | grep -qx "$CONTAINER"; then
    PRIV="$(docker inspect "$CONTAINER" --format '{{.HostConfig.Privileged}}' 2>/dev/null || echo true)"
    PORTS="$(docker inspect "$CONTAINER" --format '{{json .HostConfig.PortBindings}}' 2>/dev/null || echo null)"
    SECOPT="$(docker inspect "$CONTAINER" --format '{{json .HostConfig.SecurityOpt}}' 2>/dev/null || echo null)"

    if [ "$PRIV" = "false" ]; then
        pass "container is not privileged"
    else
        fail "container is privileged"
    fi

    if [ "$PORTS" = "{}" ] || [ "$PORTS" = "null" ] || [ -z "$PORTS" ]; then
        pass "no host ports published from container"
    else
        fail "container publishes ports: ${PORTS}"
    fi

    if echo "$SECOPT" | grep -q "no-new-privileges"; then
        pass "no-new-privileges security option is set"
    else
        fail "no-new-privileges security option is missing"
    fi

    if docker inspect "$CONTAINER" --format '{{json .HostConfig.Binds}}' 2>/dev/null | grep -q 'docker.sock'; then
        fail "docker socket is mounted into container"
    else
        pass "docker socket is not mounted into container"
    fi
else
    echo "  Skipped container inspect — container is not running."
fi

echo ""
echo "[3/5] Workspace mount"
MARKER="codex-universal-test-$(date +%s)"
echo "$MARKER" > "/root/workspace/${MARKER}.txt"
if docker exec "$CONTAINER" test -f "/workspace/${MARKER}.txt" 2>/dev/null; then
    pass "host /root/workspace is mounted at /workspace in the container"
    rm -f "/root/workspace/${MARKER}.txt"
else
    fail "workspace mount is not visible inside the container"
fi

echo ""
echo "[4/5] Configured language runtimes"
if ! docker ps --format '{{.Names}}' | grep -qx "$CONTAINER"; then
    echo "  Skipped — container is not running."
else
    docker exec "$CONTAINER" bash -lc '
set -euo pipefail

check_version() {
    local label="$1"
    local cmd="$2"
    if eval "$cmd" >/dev/null 2>&1; then
        echo "  OK: ${label} — $(eval "$cmd" 2>&1 | head -1)"
    else
        echo "  FAIL: ${label} — command failed: ${cmd}"
        exit 1
    fi
}

/opt/codex/setup_universal.sh >/dev/null

check_version "Python (${CODEX_ENV_PYTHON_VERSION:-default})" "python3 --version"
check_version "Node.js (${CODEX_ENV_NODE_VERSION:-default})" "node --version"
check_version "Rust (${CODEX_ENV_RUST_VERSION:-default})" "rustc --version"
check_version "Go (${CODEX_ENV_GO_VERSION:-default})" "go version"
check_version "Ruby (${CODEX_ENV_RUBY_VERSION:-default})" "ruby --version"
check_version "PHP (${CODEX_ENV_PHP_VERSION:-default})" "php --version | head -1"

php_min_for_major() {
    case "$1" in
        8.2) echo "8.2.37" ;;
        8.3) echo "8.3.38" ;;
        8.4) echo "8.4.29" ;;
        8.5) echo "8.5.14" ;;
        *) echo "" ;;
    esac
}

node_min_for_major() {
    case "$1" in
        22) echo "22.24.0" ;;
        24) echo "24.24.0" ;;
        *) echo "" ;;
    esac
}

java_min_for_major() {
    case "$1" in
        25) echo "25.0.5.1" ;;
        21) echo "21.0.13.1" ;;
        17) echo "17.0.21.1" ;;
        11) echo "11.0.33.1" ;;
        *) echo "" ;;
    esac
}

version_ge() {
    # bash -lc outer quoting: avoid ANSI-C newlines and nested apostrophes here.
    local lower
    lower="$(printf "%s\n%s\n" "$1" "$2" | sort -V | sed -n "1p")"
    [ "${lower}" = "$2" ]
}

ruby_min="3.4.13"
ruby_actual="$(ruby -e '"'"'print RUBY_VERSION'"'"')"
if version_ge "${ruby_actual}" "${ruby_min}"; then
    echo "  OK: Ruby ${ruby_actual} meets minimum ${ruby_min} (CVE-2026-132825 / GHSA-34m4-m9fh-gqp5)"
else
    echo "  FAIL: Ruby ${ruby_actual} is below minimum ${ruby_min} for CVE-2026-132825"
    exit 1
fi

php_major="${CODEX_ENV_PHP_VERSION:-8.4}"
php_min="$(php_min_for_major "${php_major}")"
php_actual="$(php -r "echo PHP_VERSION;")"
if [ -n "${php_min}" ] && version_ge "${php_actual}" "${php_min}"; then
    echo "  OK: PHP ${php_actual} meets minimum ${php_min} (2026-12-17 PHP security releases; CVE-2026-128988 et al.)"
else
    echo "  FAIL: PHP ${php_actual} is below minimum ${php_min} for CODEX_ENV_PHP_VERSION=${php_major}"
    exit 1
fi

for major in 8.2 8.3 8.4 8.5; do
  min="$(php_min_for_major "${major}")"
  snap_php="/root/.phpenv/versions/${major}snapshot/bin/php"
  if [ -x "${snap_php}" ]; then
    shipped_actual="$("${snap_php}" -r "echo PHP_VERSION;")"
    if version_ge "${shipped_actual}" "${min}"; then
      echo "  OK: shipped PHP ${major} → ${shipped_actual} (>= ${min}, 2026-12-17 security releases)"
    else
      echo "  FAIL: shipped PHP ${major} is ${shipped_actual} (need >= ${min})"
      exit 1
    fi
  else
    echo "  FAIL: missing phpenv snapshot for PHP ${major} at ${snap_php}"
    exit 1
  fi
done

node_major="${CODEX_ENV_NODE_VERSION:-22}"
node_min="$(node_min_for_major "${node_major}")"
node_actual="$(node -v | sed 's/^v//')"
node_actual_major="${node_actual%%.*}"
if [ -n "${node_min}" ] \
    && [ "${node_actual_major}" = "${node_major}" ] \
    && version_ge "${node_actual}" "${node_min}"; then
    echo "  OK: Node.js ${node_actual} meets minimum ${node_min} (Dec 9 2026 + CVE-2026-111497)"
else
    echo "  FAIL: Node.js ${node_actual} does not satisfy CODEX_ENV_NODE_VERSION=${node_major} (>= ${node_min:-unsupported})"
    exit 1
fi

# Confirm every shipped patched major is present (not only the active default).
export NVM_DIR="${NVM_DIR:-/root/.nvm}"
set +u
# shellcheck source=/dev/null
. "${NVM_DIR}/nvm.sh"
for major in 22 24; do
    min="$(node_min_for_major "${major}")"
    nvm use "${major}" >/dev/null
    actual="$(node -v | sed 's/^v//')"
    actual_major="${actual%%.*}"
    if [ "${actual_major}" = "${major}" ] && version_ge "${actual}" "${min}"; then
        echo "  OK: shipped Node ${major} → ${actual} (>= ${min}, Dec 9 2026 security releases)"
    else
        echo "  FAIL: shipped Node ${major} is ${actual} (need >= ${min})"
        exit 1
    fi
done
nvm use "${node_major}" >/dev/null
set -u

check_version "Java (${CODEX_ENV_JAVA_VERSION:-default})" "java -version 2>&1 | head -1"

java_major="${CODEX_ENV_JAVA_VERSION:-21}"
java_min="$(java_min_for_major "${java_major}")"
java_line="$(java -version 2>&1 | head -1)"
java_actual="$(echo "${java_line}" | sed -n "s/.*version \"\\([^\"]*\\)\".*/\\1/p")"
if [ -n "${java_min}" ] && [ -n "${java_actual}" ] && version_ge "${java_actual}" "${java_min}"; then
    echo "  OK: Java ${java_actual} meets Temurin minimum ${java_min} (CVE-2026-114938)"
else
    echo "  FAIL: Java ${java_actual:-unknown} does not satisfy CODEX_ENV_JAVA_VERSION=${java_major} (>= ${java_min:-unsupported}): ${java_line}"
    exit 1
fi

# Confirm shipped Temurin majors remain present.
for major in 25 21 17 11; do
    min="$(java_min_for_major "${major}")"
    line="$(mise exec "java@${major}" -- java -version 2>&1 | head -1)"
    actual="$(echo "${line}" | sed -n "s/.*version \"\\([^\"]*\\)\".*/\\1/p")"
    if [ -n "${actual}" ] && version_ge "${actual}" "${min}"; then
        echo "  OK: shipped Java ${major} → ${actual} (>= ${min}, Temurin / CVE-2026-114938)"
    else
        echo "  FAIL: shipped Java ${major} is ${actual:-missing} (need >= ${min}): ${line}"
        exit 1
    fi
done

erlang_min="27.3.4.21"
erlang_actual="$(mise current erlang 2>/dev/null || true)"
if [ -z "${erlang_actual}" ]; then
    # Highest installed (sort -V), not jq .[0] — install list order is undefined.
    erlang_actual="$(mise ls --installed --json erlang | jq -r ".[].version // empty" | sort -V | tail -1)"
fi
if [ -n "${erlang_actual}" ] && version_ge "${erlang_actual}" "${erlang_min}"; then
    echo "  OK: Erlang ${erlang_actual} meets minimum ${erlang_min} (Dec 9 2026 OTP security patch)"
else
    echo "  FAIL: Erlang ${erlang_actual:-missing} is below minimum ${erlang_min}"
    exit 1
fi

assert_pkg_ge() {
  local pkg="$1" min="$2" actual
  actual="$(dpkg-query -W -f='\''${Version}'\'' "${pkg}" 2>/dev/null || true)"
  if [ -z "${actual}" ] || ! dpkg --compare-versions "${actual}" ge "${min}"; then
    echo "  FAIL: ${pkg} ${actual:-missing} is below minimum ${min}"
    exit 1
  fi
  echo "  OK: ${pkg} ${actual} (>= ${min})"
}
assert_pkg_ge libbrotli1 "1.1.0-2ubuntu0.1"
assert_pkg_ge zlib1g "1:1.3.dfsg-3.1ubuntu2.3"
assert_pkg_ge apt "2.8.4ubuntu0.1"

check_version "Swift (${CODEX_ENV_SWIFT_VERSION:-default})" "swift --version | head -1"
check_version "Bun (bundled)" "bun --version"

bun_min="1.4.4"
bun_actual="$(bun --version)"
if version_ge "${bun_actual}" "${bun_min}"; then
    echo "  OK: Bun ${bun_actual} meets minimum ${bun_min} (CVE-2026-111497)"
else
    echo "  FAIL: Bun ${bun_actual} is below minimum ${bun_min}"
    exit 1
fi
' || FAILURES=$((FAILURES + 1))
fi

echo ""
echo "[5/5] Quick compile/run smoke test"
if docker ps --format '{{.Names}}' | grep -qx "$CONTAINER"; then
    docker exec "$CONTAINER" bash -lc '
set -euo pipefail
cd /workspace
python3 -c "print(\"python smoke ok\")"
node -e "console.log(\"node smoke ok\")"
' && pass "Python and Node smoke tests passed" || fail "Python or Node smoke test failed"
else
    echo "  Skipped — container is not running."
fi

echo ""
if [ "$FAILURES" -eq 0 ]; then
    echo "All runtime and security tests passed."
    exit 0
fi

echo "$FAILURES test group(s) failed. Check:"
echo "  systemctl status codex-universal"
echo "  docker logs codex-universal"
echo "  /opt/codex-universal/status-codex-universal.sh"
exit 1
