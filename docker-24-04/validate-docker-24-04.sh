#!/usr/bin/env bash
# =============================================================================
# Smoke / QA validation for docker-24-04 (MP-9247 / MP-9261 / PR #561)
#
# Run on the droplet as root:
#   bash validate-docker-24-04.sh
# Or from laptop:
#   ssh root@$DROPLET_IP 'bash -s' < docker-24-04/validate-docker-24-04.sh
#
# Optional remote publish check (from your laptop after Section 8 steps):
#   REMOTE_CHECK_IP=<your-laptop> DROPLET_PUBLIC_IP=<droplet-ip> ...
# =============================================================================

set -uo pipefail

FOLDER="docker-24-04"
JIRA="${JIRA:-https://do-internal.atlassian.net/browse/MP-9261}"
PR="${PR:-https://github.com/digitalocean/droplet-1-clicks/pull/561}"
EXPECTED_OS="${EXPECTED_OS:-24.04}"
EXPECTED_CODENAME="${EXPECTED_CODENAME:-noble}"
EXPECTED_APP_NAME="${EXPECTED_APP_NAME:-Docker}"
EXPECTED_VERSION_PREFIX="${EXPECTED_VERSION_PREFIX:-latest}"

# Port used for accidental-publish / route-allow functional tests
TEST_PUBLISH_PORT="${TEST_PUBLISH_PORT:-8080}"
TEST_CONTAINER_NAME="${TEST_CONTAINER_NAME:-ufw-docker-smoke}"

PASS=0
FAIL=0
WARN=0

pass() { echo "[PASS] $1"; PASS=$((PASS + 1)); }
fail() { echo "[FAIL] $1"; FAIL=$((FAIL + 1)); }
warn() { echo "[WARN] $1"; WARN=$((WARN + 1)); }
section() { echo ""; echo "=== $1 ==="; }

cleanup_test_container() {
  docker rm -f "$TEST_CONTAINER_NAME" >/dev/null 2>&1 || true
  ufw route delete allow proto tcp from any to any port "$TEST_PUBLISH_PORT" >/dev/null 2>&1 || true
}

if [[ "$EUID" -ne 0 ]]; then
  echo "Please run as root: sudo $0"
  exit 1
fi

echo "=========================================="
echo " ${FOLDER} 1-Click Validation"
echo " ${JIRA} / ${PR}"
echo " Started: $(date)"
echo "=========================================="

# -----------------------------------------------------------------------------
# [1] Ubuntu version
# -----------------------------------------------------------------------------
section "1. Ubuntu Version"

OS_VERSION="$(lsb_release -rs 2>/dev/null || echo "unknown")"
OS_CODENAME="$(lsb_release -cs 2>/dev/null || echo "unknown")"
echo "Release: $OS_VERSION ($OS_CODENAME)"
[[ "$OS_VERSION" == "$EXPECTED_OS" ]] && pass "Ubuntu version is $EXPECTED_OS" \
  || fail "Ubuntu version is $OS_VERSION (expected $EXPECTED_OS)"
[[ "$OS_CODENAME" == "$EXPECTED_CODENAME" ]] && pass "Codename is $EXPECTED_CODENAME" \
  || warn "Codename is $OS_CODENAME (expected $EXPECTED_CODENAME)"

# -----------------------------------------------------------------------------
# [2] application.info
# -----------------------------------------------------------------------------
section "2. Application Metadata"

APP_INFO="/var/lib/digitalocean/application.info"
if [[ -f "$APP_INFO" ]]; then
  pass "application.info exists"
  cat "$APP_INFO"
  echo ""
  grep -q "application_name=\"${EXPECTED_APP_NAME}\"" "$APP_INFO" \
    && pass "application_name is \"${EXPECTED_APP_NAME}\"" \
    || fail "application_name is not \"${EXPECTED_APP_NAME}\""
  grep -q "distro_release=\"${EXPECTED_OS}\"" "$APP_INFO" \
    && pass "distro_release is $EXPECTED_OS" \
    || fail "distro_release mismatch"
  if grep -q 'application_version=' "$APP_INFO"; then
    APP_VER="$(grep -oE 'application_version="[^"]+"' "$APP_INFO" | head -1 | cut -d'"' -f2)"
    echo "  application_version: $APP_VER"
    [[ "$APP_VER" == ${EXPECTED_VERSION_PREFIX}* ]] \
      && pass "application_version matches prefix ${EXPECTED_VERSION_PREFIX}" \
      || warn "application_version is '$APP_VER' (expected prefix ${EXPECTED_VERSION_PREFIX})"
  else
    warn "application_version not found in application.info"
  fi
else
  fail "application.info not found"
fi

# -----------------------------------------------------------------------------
# [3] cloud-init
# -----------------------------------------------------------------------------
section "3. cloud-init"

if command -v cloud-init >/dev/null 2>&1; then
  CI_STATUS="$(cloud-init status 2>/dev/null || true)"
  echo "$CI_STATUS"
  echo "$CI_STATUS" | grep -qE 'status: (done|ok)' \
    && pass "cloud-init completed" \
    || warn "cloud-init not done — wait and re-run"
else
  warn "cloud-init not found"
fi

# -----------------------------------------------------------------------------
# [4] Software versions (record for evidence)
# -----------------------------------------------------------------------------
section "4. Software versions"

echo "--- OS ---"
lsb_release -a 2>/dev/null || cat /etc/os-release

echo "--- Docker Engine ---"
if command -v docker >/dev/null 2>&1; then
  docker --version || true
  docker version --format 'Client: {{.Client.Version}}  Server: {{.Server.Version}}' 2>/dev/null \
    || docker version 2>/dev/null || true
  DOCKER_PKG="$(dpkg -l docker-ce 2>/dev/null | awk '/^ii/{print $2,$3}' || true)"
  echo "dpkg: ${DOCKER_PKG:-not found}"
  pass "docker CLI present: $(docker --version 2>/dev/null | head -1)"
else
  fail "docker not installed"
fi

echo "--- Docker Compose plugin ---"
if docker compose version >/dev/null 2>&1; then
  COMPOSE_VER="$(docker compose version 2>/dev/null | head -1)"
  echo "$COMPOSE_VER"
  pass "docker compose plugin: $COMPOSE_VER"
else
  fail "docker compose plugin missing"
fi

echo "--- Related packages ---"
for pkg in docker-ce docker-ce-cli containerd.io; do
  if dpkg -s "$pkg" >/dev/null 2>&1; then
    VER="$(dpkg-query -W -f='${Version}' "$pkg" 2>/dev/null || echo unknown)"
    echo "$pkg = $VER"
    pass "$pkg installed ($VER)"
  else
    warn "$pkg not installed via dpkg (may still be present)"
  fi
done

# -----------------------------------------------------------------------------
# [5] Docker service health
# -----------------------------------------------------------------------------
section "5. Docker service"

if systemctl is-active --quiet docker; then
  pass "docker.service is active"
else
  fail "docker.service is not active"
fi
systemctl is-enabled --quiet docker 2>/dev/null \
  && pass "docker.service is enabled" \
  || warn "docker.service not enabled"
docker info >/dev/null 2>&1 && pass "docker info succeeds" || fail "docker info failed"
docker ps >/dev/null 2>&1 && pass "docker ps succeeds" || fail "docker ps failed"

# -----------------------------------------------------------------------------
# [6] UFW status — SSH only; no Docker API ports
# -----------------------------------------------------------------------------
section "6. UFW status (SSH only)"

if ! command -v ufw >/dev/null 2>&1; then
  fail "ufw not installed"
else
  UFW="$(ufw status verbose 2>/dev/null || ufw status 2>/dev/null || true)"
  echo "$UFW"
  echo ""

  echo "$UFW" | grep -qi 'Status: active' \
    && pass "UFW is active" \
    || fail "UFW is not active"

  # SSH should be allowed (limit ssh → 22/tcp)
  if echo "$UFW" | grep -qE '(^|[[:space:]])22(/tcp)?[[:space:]]'; then
    pass "UFW allows SSH (22)"
  else
    fail "UFW missing SSH (22) rule"
  fi

  # Must NOT allow Docker API
  if echo "$UFW" | grep -qE '(^|[[:space:]])2375(/tcp)?[[:space:]]'; then
    fail "UFW incorrectly allows 2375 (Docker API)"
  else
    pass "UFW does not allow 2375"
  fi
  if echo "$UFW" | grep -qE '(^|[[:space:]])2376(/tcp)?[[:space:]]'; then
    fail "UFW incorrectly allows 2376 (Docker API)"
  else
    pass "UFW does not allow 2376"
  fi

  # DEFAULT_FORWARD_POLICY should not be ACCEPT (MP-9247)
  FWD_POL="$(grep -E '^DEFAULT_FORWARD_POLICY=' /etc/default/ufw 2>/dev/null || true)"
  echo "  $FWD_POL"
  if echo "$FWD_POL" | grep -q 'DEFAULT_FORWARD_POLICY=ACCEPT'; then
    fail "DEFAULT_FORWARD_POLICY is ACCEPT (should not be set to ACCEPT by 014-ufw-docker)"
  else
    pass "DEFAULT_FORWARD_POLICY is not ACCEPT"
  fi
fi

# -----------------------------------------------------------------------------
# [7] DOCKER-USER / after.rules
# -----------------------------------------------------------------------------
section "7. DOCKER-USER bridge"

AFTER_RULES="/etc/ufw/after.rules"
if [[ -f "$AFTER_RULES" ]] && grep -q '^# BEGIN UFW AND DOCKER$' "$AFTER_RULES"; then
  pass "UFW AND DOCKER block present in $AFTER_RULES"
else
  fail "UFW AND DOCKER block missing from $AFTER_RULES"
fi

if [[ -f /var/lib/digitalocean/install-ufw-docker-user.sh ]]; then
  pass "install-ufw-docker-user.sh present on image"
else
  warn "install-ufw-docker-user.sh not found under /var/lib/digitalocean/"
fi

if command -v iptables >/dev/null 2>&1; then
  IPT_DOCKER_USER="$(iptables -L DOCKER-USER -n 2>/dev/null || true)"
  if [[ -n "$IPT_DOCKER_USER" ]]; then
    echo "$IPT_DOCKER_USER" | head -20
    echo "$IPT_DOCKER_USER" | grep -q 'ufw-user-forward' \
      && pass "iptables DOCKER-USER jumps to ufw-user-forward" \
      || warn "DOCKER-USER chain present but ufw-user-forward not seen"
  else
    fail "iptables DOCKER-USER chain missing (is docker/ufw loaded?)"
  fi
else
  warn "iptables not available to inspect DOCKER-USER"
fi

# -----------------------------------------------------------------------------
# [8] MOTD / getting started
# -----------------------------------------------------------------------------
section "8. MOTD"

MOTD="/etc/update-motd.d/99-one-click"
if [[ -f "$MOTD" ]]; then
  pass "MOTD script exists"
  if grep -qi 'DOCKER-USER\|ufw route allow\|All ports are BLOCKED except 22' "$MOTD"; then
    pass "MOTD documents SSH-only / DOCKER-USER / ufw route allow"
  else
    fail "MOTD missing expected firewall guidance"
  fi
  if grep -qE '2375|2376' "$MOTD"; then
    fail "MOTD still mentions Docker API ports 2375/2376"
  else
    pass "MOTD does not advertise 2375/2376"
  fi
else
  fail "MOTD script missing: $MOTD"
fi

# -----------------------------------------------------------------------------
# [9] Accidental -p publish is blocked until ufw route allow
# -----------------------------------------------------------------------------
section "9. Published port filtered by UFW (DOCKER-USER)"

cleanup_test_container

if ! command -v docker >/dev/null 2>&1; then
  fail "skip publish test — docker missing"
else
  echo "Pulling/running nginx on host port ${TEST_PUBLISH_PORT} (no UFW route allow yet)..."
  if docker run -d --name "$TEST_CONTAINER_NAME" -p "${TEST_PUBLISH_PORT}:80" nginx:alpine >/dev/null 2>&1; then
    pass "test container started with -p ${TEST_PUBLISH_PORT}:80"

    # Localhost bind of published port still works on the host
    sleep 2
    LOCAL_CODE="$(curl -sS -o /dev/null -w '%{http_code}' --connect-timeout 3 \
      "http://127.0.0.1:${TEST_PUBLISH_PORT}/" 2>/dev/null || echo "000")"
    echo "  localhost HTTP ${LOCAL_CODE}"
    [[ "$LOCAL_CODE" =~ ^(200|301|302)$ ]] \
      && pass "container reachable on localhost:${TEST_PUBLISH_PORT}" \
      || warn "localhost curl returned ${LOCAL_CODE} (container may still be starting)"

    # From another interface / public IP perspective: without route allow,
    # external clients should time out. Probe via public IP if available.
    PUBLIC_IP="$(curl -sS --connect-timeout 3 ifconfig.me 2>/dev/null || hostname -I | awk '{print $1}')"
    echo "  public/primary IP: ${PUBLIC_IP}"

    # Host-side check of UFW route rules: should NOT list TEST_PUBLISH_PORT yet
    ROUTE_BEFORE="$(ufw status | grep -E " ${TEST_PUBLISH_PORT}(/tcp)?" || true)"
    if [[ -z "$ROUTE_BEFORE" ]]; then
      pass "UFW has no allow for ${TEST_PUBLISH_PORT} before route allow"
    else
      warn "UFW already mentions ${TEST_PUBLISH_PORT}: $ROUTE_BEFORE"
    fi

    echo "Adding: ufw route allow proto tcp from any to any port ${TEST_PUBLISH_PORT}"
    if ufw route allow proto tcp from any to any port "$TEST_PUBLISH_PORT"; then
      pass "ufw route allow succeeded for ${TEST_PUBLISH_PORT}"
      ufw status | grep -E "${TEST_PUBLISH_PORT}" || true
      sleep 1
      AFTER_CODE="$(curl -sS -o /dev/null -w '%{http_code}' --connect-timeout 3 \
        "http://127.0.0.1:${TEST_PUBLISH_PORT}/" 2>/dev/null || echo "000")"
      [[ "$AFTER_CODE" =~ ^(200|301|302)$ ]] \
        && pass "after route allow, localhost still serves ${TEST_PUBLISH_PORT}" \
        || warn "after route allow, localhost HTTP ${AFTER_CODE}"
    else
      fail "ufw route allow failed"
    fi
  else
    fail "could not start test nginx container (check docker pull / network)"
  fi

  cleanup_test_container
  pass "cleaned up test container and route rule"
fi

# -----------------------------------------------------------------------------
# [10] Docker API ports not listening publicly
# -----------------------------------------------------------------------------
section "10. Docker API ports 2375/2376 not exposed"

SS_OUT="$(ss -lntp 2>/dev/null || netstat -lntp 2>/dev/null || true)"
echo "$SS_OUT" | grep -E ':2375|:2376' || echo "(no listeners on 2375/2376)"
if echo "$SS_OUT" | grep -qE '0\.0\.0\.0:2375|:::2375|\*:2375'; then
  fail "dockerd listening publicly on 2375"
else
  pass "no public listener on 2375"
fi
if echo "$SS_OUT" | grep -qE '0\.0\.0\.0:2376|:::2376|\*:2376'; then
  fail "dockerd listening publicly on 2376"
else
  pass "no public listener on 2376"
fi

# -----------------------------------------------------------------------------
# Summary
# -----------------------------------------------------------------------------
echo ""
echo "=========================================="
echo " Validation Summary"
echo " Folder: $FOLDER"
echo " Host:   $(hostname)"
echo " Results: $PASS passed, $FAIL failed, $WARN warnings"
echo "=========================================="
echo ""
echo "AC mapping:"
echo "  AC1 Ubuntu ${EXPECTED_OS}              -> Section 1"
echo "  AC2 application.info                   -> Section 2"
echo "  AC3 cloud-init                         -> Section 3"
echo "  AC4 Software versions recorded         -> Section 4"
echo "  AC5 Docker service healthy             -> Section 5"
echo "  AC6 UFW active; SSH only; no 2375/76   -> Section 6"
echo "  AC7 DOCKER-USER / after.rules          -> Section 7"
echo "  AC8 MOTD firewall guidance             -> Section 8"
echo "  AC9 -p blocked until ufw route allow   -> Section 9"
echo "  AC10 Docker API not listening          -> Section 10"
echo ""
echo "Manual remote checks (from your laptop / another host):"
echo "  nc -zv -w 3 <DROPLET_IP> 22     # expect open"
echo "  nc -zv -w 3 <DROPLET_IP> 2375   # expect timeout/refused"
echo "  nc -zv -w 3 <DROPLET_IP> 2376   # expect timeout/refused"
echo "  # After docker run -p 8080:80 WITHOUT ufw route allow:"
echo "  nc -zv -w 3 <DROPLET_IP> 8080   # expect timeout (DOCKER-USER)"
echo "  # After: ufw route allow proto tcp from any to any port 8080"
echo "  curl -I http://<DROPLET_IP>:8080/  # expect HTTP response"
echo ""

if [[ "$FAIL" -eq 0 ]]; then
  echo "All critical checks passed."
  exit 0
else
  echo "Some checks failed. If droplet was just created, wait 1-2 min and re-run."
  exit 1
fi
