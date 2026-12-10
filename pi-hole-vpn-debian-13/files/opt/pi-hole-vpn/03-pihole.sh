#!/bin/bash
# Unattended Pi-hole v6 install (requires wg0 already up).
# Prefers Packer-baked source under /var/lib/digitalocean/pihole-cache/.
set -euo pipefail

export DEBIAN_FRONTEND=noninteractive
export PATH="/usr/local/sbin:/usr/local/bin:/usr/sbin:/usr/bin:/sbin:/bin"

TARGET_VERSION="$(cat /var/lib/digitalocean/pihole-target-version 2>/dev/null || echo 6.6)"
TAG="v${TARGET_VERSION#v}"
CACHE="/var/lib/digitalocean/pihole-cache"
WEB_DIR="/var/www/html/admin"
DNS_GUARDIAN_PID=""

echo "STEP 1: Pre-seed Pi-hole config for unattended install..."
mkdir -p /etc/pihole /var/www/html
# Re-seed when install is incomplete so retries do not keep a broken/partial
# pihole.toml. Do NOT gate on `systemctl cat pihole-FTL` — Packer bakes that
# unit into the image, so it is always present even before Pi-hole is installed.
if [ ! -f /etc/pihole/pihole.toml ] \
   || ! command -v pihole >/dev/null 2>&1 \
   || [ ! -f /root/.pihole_password ] \
   || [ ! -f /etc/pihole/gravity.db ]; then
  cp /etc/pihole/pihole.toml.seed /etc/pihole/pihole.toml
  echo "Seeded /etc/pihole/pihole.toml from pihole.toml.seed"
fi
chmod 644 /etc/pihole/pihole.toml

echo "STEP 1b: Host DNS (lock public resolvers for install)..."
# FTL listens only on wg0 (listeningMode=SINGLE). If resolv.conf becomes
# 127.0.0.1, gravity's getent hangs and the installer dies waiting for DNS.
# Keep the Droplet on DO/public resolvers for the whole install.
/opt/pi-hole-vpn/00-ensure-host-dns.sh --lock || /opt/pi-hole-vpn/00-ensure-host-dns.sh

echo "STEP 2: Install Pi-hole ${TAG} (prefer image cache)..."
tmpdir="$(mktemp -d)"
cleanup() {
  stop_dns_guardian
  /opt/pi-hole-vpn/00-ensure-host-dns.sh --unlock >/dev/null 2>&1 || \
    /opt/pi-hole-vpn/00-ensure-host-dns.sh >/dev/null 2>&1 || true
  rm -rf "${tmpdir}"
}
trap cleanup EXIT

stop_dns_guardian() {
  if [ -n "${DNS_GUARDIAN_PID}" ] && kill -0 "${DNS_GUARDIAN_PID}" 2>/dev/null; then
    kill "${DNS_GUARDIAN_PID}" 2>/dev/null || true
    wait "${DNS_GUARDIAN_PID}" 2>/dev/null || true
  fi
  DNS_GUARDIAN_PID=""
}

# Re-apply public resolvers if the installer/FTL rewrites resolv.conf.
start_dns_guardian() {
  stop_dns_guardian
  (
    while true; do
      if ! grep -q 'nameserver 1.1.1.1' /etc/resolv.conf 2>/dev/null; then
        /opt/pi-hole-vpn/00-ensure-host-dns.sh --lock >/dev/null 2>&1 || \
          /opt/pi-hole-vpn/00-ensure-host-dns.sh >/dev/null 2>&1 || true
      fi
      sleep 2
    done
  ) &
  DNS_GUARDIAN_PID=$!
}

# After install, point repos at GitHub so `pihole -up` works.
# Do NOT do this before basic-install.sh — the installer calls getGitFiles →
# git pull, and a cache-cloned repo has no usable GitHub upstream yet.
fix_github_remotes() {
  if [ -d /etc/.pihole/.git ]; then
    git -C /etc/.pihole remote set-url origin https://github.com/pi-hole/pi-hole.git || true
  fi
  if [ -d "${WEB_DIR}/.git" ]; then
    git -C "${WEB_DIR}" remote set-url origin https://github.com/pi-hole/web.git || true
  fi
}

# Clone a bare cache into dest on branch master with origin→bare so the
# installer's update_repo (`git pull`) succeeds. Tag-only caches are detached
# and cause: "Could not update local repository".
seed_repo_from_cache() {
  local bare="$1"
  local dest="$2"

  [ -d "${bare}" ] || return 1
  git --git-dir="${bare}" branch -f master HEAD >/dev/null 2>&1 || true
  git --git-dir="${bare}" symbolic-ref HEAD refs/heads/master >/dev/null 2>&1 || true

  rm -rf "${dest}"
  mkdir -p "$(dirname "${dest}")"
  git clone "${bare}" "${dest}"
  git -C "${dest}" checkout -B master >/dev/null
  git -C "${dest}" remote set-url origin "${bare}"
  git -C "${dest}" branch --set-upstream-to=origin/master master >/dev/null 2>&1 || true

  if ! git -C "${dest}" pull --no-rebase --quiet; then
    echo "WARNING: git pull from cache failed for ${dest}" >&2
    return 1
  fi
  return 0
}

seed_from_cache() {
  if [ ! -d "${CACHE}/pi-hole.git" ]; then
    return 1
  fi
  echo "Using Packer-baked Pi-hole source cache..." >&2
  rm -rf /etc/.pihole "${WEB_DIR}"

  if ! seed_repo_from_cache "${CACHE}/pi-hole.git" /etc/.pihole; then
    echo "WARNING: cache seed for /etc/.pihole unusable; will try GitHub" >&2
    rm -rf /etc/.pihole
    return 1
  fi

  if [ -d "${CACHE}/web.git" ]; then
    if ! seed_repo_from_cache "${CACHE}/web.git" "${WEB_DIR}"; then
      echo "WARNING: cache seed for web UI failed; installer may clone from GitHub" >&2
      rm -rf "${WEB_DIR}"
    fi
  fi

  if [ -f "/etc/.pihole/automated install/basic-install.sh" ]; then
    return 0
  fi
  rm -rf /etc/.pihole "${WEB_DIR}"
  return 1
}

harden_installer_enable() {
  local install_sh="$1"
  [ -f "${install_sh}" ] || return 0
  sed -i \
    's/systemctl -q enable "${1}"/timeout 45 systemctl -q enable "${1}" || true/' \
    "${install_sh}"
}

# Install Packer-baked FTL into /usr/bin (amd64 / x86_64 Marketplace only).
# Does not depend on the installer download path or GitHub DNS.
ensure_ftl_from_cache() {
  local cached_dir="${CACHE}"
  local cached_bin="${cached_dir}/pihole-FTL-amd64"
  local cached_sum="${cached_dir}/pihole-FTL-amd64.sha1"

  if [ -x /usr/bin/pihole-FTL ]; then
    return 0
  fi

  if [ ! -f "${cached_bin}" ]; then
    echo "ERROR: missing baked FTL binary ${cached_bin} (amd64-only image)" >&2
    return 1
  fi

  if [ -f "${cached_sum}" ]; then
    # Verify in a temp dir so the sha1 filename matches pihole-FTL-amd64.
    local vdir
    vdir="$(mktemp -d)"
    cp "${cached_bin}" "${vdir}/pihole-FTL-amd64"
    cp "${cached_sum}" "${vdir}/pihole-FTL-amd64.sha1"
    if ! (cd "${vdir}" && sha1sum --status -c pihole-FTL-amd64.sha1); then
      rm -rf "${vdir}"
      echo "ERROR: baked FTL binary failed checksum ${cached_sum}" >&2
      return 1
    fi
    rm -rf "${vdir}"
  fi

  install -T -m 0755 "${cached_bin}" /usr/bin/pihole-FTL
  hash -r 2>/dev/null || true
  if [ ! -x /usr/bin/pihole-FTL ]; then
    echo "ERROR: failed to install /usr/bin/pihole-FTL from cache" >&2
    return 1
  fi
  echo "Installed /usr/bin/pihole-FTL from image cache (${cached_bin})"
}

# Match basic-install create_pihole_user — FTL unit runs as User=pihole.
ensure_pihole_user() {
  if ! getent group pihole >/dev/null 2>&1; then
    groupadd --system pihole
  fi
  if ! id -u pihole >/dev/null 2>&1; then
    useradd --system --no-user-group -g pihole \
      -s "$(command -v nologin || echo /usr/sbin/nologin)" pihole
  elif ! id -nG pihole 2>/dev/null | grep -qw pihole; then
    usermod -g pihole pihole || true
  fi
  if ! id -u pihole >/dev/null 2>&1; then
    echo "ERROR: failed to create pihole user" >&2
    return 1
  fi
}

# Install pihole-FTL.service (+ prestart/poststop) from seeded repo or bare cache.
# Drop-ins alone are not a unit — without this, systemctl reports
# "Unit pihole-FTL.service could not be found" when the installer never reached
# installConfigs (or timed out before it).
ensure_ftl_unit() {
  local repo=""
  local tmp_extract=""
  local unit_src=""
  local cand

  # Packer (or a prior run) may already have baked a loadable unit. Do not
  # fail later just because /etc/.pihole is gone and git archive fails —
  # that recreated "Unit pihole-FTL.service could not be found" class failures.
  if systemctl cat pihole-FTL >/dev/null 2>&1; then
    ensure_pihole_user || true
    return 0
  fi
  if [ -f /etc/systemd/system/pihole-FTL.service ]; then
    systemctl daemon-reload || true
    if systemctl cat pihole-FTL >/dev/null 2>&1; then
      ensure_pihole_user || true
      return 0
    fi
  fi

  for cand in "${INSTALL_ROOT:-}" /etc/.pihole; do
    if [ -n "${cand}" ] && [ -f "${cand}/advanced/Templates/pihole-FTL.systemd" ]; then
      repo="${cand}"
      break
    fi
  done

  if [ -z "${repo}" ] && [ -d "${CACHE}/pi-hole.git" ]; then
    tmp_extract="$(mktemp -d)"
    if git --git-dir="${CACHE}/pi-hole.git" archive HEAD \
         advanced/Templates/pihole-FTL.systemd \
         advanced/Templates/pihole-FTL-prestart.sh \
         advanced/Templates/pihole-FTL-poststop.sh \
         | tar -x -C "${tmp_extract}" 2>/dev/null \
       && [ -f "${tmp_extract}/advanced/Templates/pihole-FTL.systemd" ]; then
      repo="${tmp_extract}"
    else
      rm -rf "${tmp_extract}"
      tmp_extract=""
    fi
  fi

  if [ -z "${repo}" ] || [ ! -f "${repo}/advanced/Templates/pihole-FTL.systemd" ]; then
    echo "ERROR: pihole-FTL.systemd template not found (repo/cache missing)" >&2
    return 1
  fi

  unit_src="${repo}/advanced/Templates/pihole-FTL.systemd"
  ensure_pihole_user
  mkdir -p /opt/pihole /etc/pihole /var/log/pihole \
    /etc/systemd/system/pihole-FTL.service.d
  chown pihole:pihole /etc/pihole /var/log/pihole 2>/dev/null || true

  install -T -m 0644 "${unit_src}" /etc/systemd/system/pihole-FTL.service
  if [ -f "${repo}/advanced/Templates/pihole-FTL-prestart.sh" ]; then
    install -T -m 0755 "${repo}/advanced/Templates/pihole-FTL-prestart.sh" \
      /opt/pihole/pihole-FTL-prestart.sh
  fi
  if [ -f "${repo}/advanced/Templates/pihole-FTL-poststop.sh" ]; then
    install -T -m 0755 "${repo}/advanced/Templates/pihole-FTL-poststop.sh" \
      /opt/pihole/pihole-FTL-poststop.sh
  fi
  # Drop stale wants links that pointed at a never-installed unit.
  if [ -L /etc/systemd/system/multi-user.target.wants/pihole-FTL.service ] \
     && [ ! -e /etc/systemd/system/multi-user.target.wants/pihole-FTL.service ]; then
    rm -f /etc/systemd/system/multi-user.target.wants/pihole-FTL.service
  fi

  systemctl daemon-reload || true
  if ! systemctl cat pihole-FTL >/dev/null 2>&1; then
    echo "ERROR: pihole-FTL.service still missing after template install" >&2
    [ -n "${tmp_extract}" ] && rm -rf "${tmp_extract}"
    return 1
  fi
  echo "Installed /etc/systemd/system/pihole-FTL.service from templates"
  [ -n "${tmp_extract}" ] && rm -rf "${tmp_extract}"
}

# Prefer Packer-baked FTL binary over GitHub download (avoids DNS failures to
# release-assets.githubusercontent.com / api.github.com during first boot).
# Uses perl (in apt_packages) — not python3 — so the patch works on minimal Debian.
# Fail-closed: if the cache binary exists but patches cannot be applied, abort
# rather than falling back to a GitHub download that will hang on broken DNS.
#
# Two patches are required:
# 1) FTLcheckUpdate — skip api.github.com metadata (fails with
#    "Failed to retrieve latest FTL release metadata" when GitHub is unreachable).
#    Pre-installing FTL would otherwise force that GitHub path.
# 2) FTLinstall — copy binary from image cache instead of curling GitHub assets.
# Also pre-installs via ensure_ftl_from_cache so gravity works even if the
# installer skips/fails FTLinstall after placing scripts + the systemd unit.
harden_ftl_use_cache() {
  local install_sh="$1"
  local cached_dir="${CACHE}"
  if [ ! -f "${install_sh}" ]; then
    echo "ERROR: missing installer script ${install_sh}" >&2
    return 1
  fi

  # DigitalOcean Marketplace droplets are x86_64; Packer bakes pihole-FTL-amd64 only.
  if [ ! -f "${cached_dir}/pihole-FTL-amd64" ]; then
    echo "ERROR: missing baked FTL binary ${cached_dir}/pihole-FTL-amd64 (amd64-only image)" >&2
    return 1
  fi

  # Best-effort pre-seed macvendor.db so FTLinstall does not need ftl.pi-hole.net
  if [ -f "${cached_dir}/macvendor.db" ]; then
    mkdir -p /etc/pihole
    cp -n "${cached_dir}/macvendor.db" /etc/pihole/macvendor.db 2>/dev/null || \
      cp "${cached_dir}/macvendor.db" /etc/pihole/macvendor.db
  fi

  # Install binary up front — gravity / finalize must not depend on FTLinstall alone.
  # FTLcheckUpdate is patched below so a present binary does NOT call api.github.com.
  ensure_ftl_from_cache

  if grep -q 'DO-CACHED-FTL-CHECK' "${install_sh}" && grep -q 'DO-CACHED-FTL' "${install_sh}"; then
    return 0
  fi

  local patch_rc=0
  FTL_CACHE_DIR="${cached_dir}" perl - "${install_sh}" <<'PERL' || patch_rc=$?
use strict;
use warnings;
my $path = $ARGV[0];
my $cached = $ENV{FTL_CACHE_DIR} // die "FTL_CACHE_DIR unset\n";
open my $fh, "<:raw", $path or die "read $path: $!\n";
local $/;
my $text = <$fh>;
close $fh;
my $changed = 0;

# --- Patch 1: FTLcheckUpdate must not call api.github.com when cache exists ---
unless ($text =~ /DO-CACHED-FTL-CHECK/) {
  my $old_check = <<'OLD';
FTLcheckUpdate() {
    # In the next section we check to see if FTL is already installed (in case of pihole -r).
OLD
  chomp $old_check;
  my $new_check = <<"NEW";
FTLcheckUpdate() {
    # DO-CACHED-FTL-CHECK: Packer-baked FTL — never hit api.github.com for metadata.
    # return 1 = up-to-date (FTLdetect continues); return 0 = run FTLinstall (cache-patched).
    _do_ftl_cache="${cached}"
    if [[ -f "\${_do_ftl_cache}/\${1}" || -f "\${_do_ftl_cache}/pihole-FTL-amd64" ]]; then
        if command -v pihole-FTL >/dev/null 2>&1; then
            printf "  %b Using Packer-baked FTL (skipping GitHub release metadata)\\n" "\${INFO}"
            return 1
        fi
        return 0
    fi
    # In the next section we check to see if FTL is already installed (in case of pihole -r).
NEW
  chomp $new_check;
  unless ($text =~ s/\Q$old_check\E/$new_check/) {
    print STDERR "ERROR: FTLcheckUpdate header not found in $path\n";
    exit 1;
  }
  $changed = 1;
  print "Patched FTLcheckUpdate to skip GitHub metadata when cache exists\n";
}

# --- Patch 2: FTLinstall prefers baked binary over GitHub asset download ---
unless ($text =~ /DO-CACHED-FTL:/) {
  my $old = <<'OLD';
    if curl -sSL --fail "${url}/${binary}" -o "${binary}"; then
        # If the download worked, get sha1 of the binary we just downloaded for verification.
        curl -sSL --fail "${url}/${binary}.sha1" -o "${binary}.sha1"
OLD
  chomp $old;
  my $new = <<"NEW";
    # DO-CACHED-FTL: prefer Packer-baked binary (no GitHub DNS required)
    _ftl_cached="${cached}/\${binary}"
    if [[ -f "\${_ftl_cached}" ]]; then
        printf " using image cache... "
        cp "\${_ftl_cached}" "\${binary}"
        if [[ -f "\${_ftl_cached}.sha1" ]]; then
            cp "\${_ftl_cached}.sha1" "\${binary}.sha1"
        else
            sha1sum "\${binary}" | awk '{print \$1 "  " FILENAME}' FILENAME="\${binary}" > "\${binary}.sha1"
        fi
    elif curl -sSL --fail "\${url}/\${binary}" -o "\${binary}"; then
        # If the download worked, get sha1 of the binary we just downloaded for verification.
        curl -sSL --fail "\${url}/\${binary}.sha1" -o "\${binary}.sha1"
NEW
  chomp $new;
  unless ($text =~ s/\Q$old\E/$new/) {
    print STDERR "ERROR: FTLinstall curl snippet not found in $path\n";
    exit 1;
  }
  $changed = 1;
  print "Patched FTLinstall to prefer cache under $cached\n";
}

if ($changed) {
  open my $out, ">:raw", $path or die "write $path: $!\n";
  print {$out} $text;
  close $out;
}
PERL

  if [ "${patch_rc}" -ne 0 ]; then
    echo "ERROR: could not patch installer for baked FTL cache in ${install_sh}" >&2
    echo "ERROR: upstream basic-install.sh changed; refusing GitHub download fallback" >&2
    return 1
  fi

  if ! grep -q 'DO-CACHED-FTL-CHECK' "${install_sh}" || ! grep -q 'DO-CACHED-FTL' "${install_sh}"; then
    echo "ERROR: FTL cache patches incomplete in ${install_sh}" >&2
    return 1
  fi
}

# Wait until pihole-FTL.service is active (same idea as assert-stack-healthy).
wait_ftl_active() {
  local seconds="${1:-45}"
  local i
  for i in $(seq 1 "${seconds}"); do
    if systemctl is-active --quiet pihole-FTL; then
      return 0
    fi
    sleep 1
  done
  echo "ERROR: pihole-FTL is not active after ${seconds}s (state: $(systemctl is-active pihole-FTL 2>/dev/null || echo unknown))" >&2
  systemctl --no-pager --full status pihole-FTL >&2 || true
  journalctl -u pihole-FTL -n 40 --no-pager >&2 || true
  return 1
}

# Start FTL after WireGuard is up. Fail-closed before gravity so a dead service
# cannot be papered over by CLI-only gravity success.
# If FTL is already active (common on retry), skip restart — `systemctl restart`
# can sit for TimeoutStopSec (60s+) and looks like a hang in onboot logs.
start_ftl_required() {
  # Never call systemctl on a missing unit (avoids "could not be found").
  ensure_ftl_unit || return 1
  ensure_ftl_from_cache || return 1
  systemctl reset-failed pihole-FTL 2>/dev/null || true
  if systemctl is-active --quiet pihole-FTL; then
    echo "pihole-FTL already active — skipping restart"
    return 0
  fi
  echo "Starting pihole-FTL..."
  # Timeouts can race while the unit is still activating — tolerate start
  # failure here, then require is-active within the wait window.
  timeout 30 systemctl start pihole-FTL 2>/dev/null \
    || timeout 45 systemctl restart pihole-FTL 2>/dev/null \
    || true
  wait_ftl_active 45
}

gravity_domain_count() {
  local n=""
  if [ -x /usr/bin/pihole-FTL ] && [ -f /etc/pihole/gravity.db ]; then
    n="$(timeout 15 pihole-FTL sqlite3 /etc/pihole/gravity.db \
      'SELECT COUNT(*) FROM gravity;' 2>/dev/null || true)"
  fi
  if [[ "${n}" =~ ^[0-9]+$ ]]; then
    printf '%s' "${n}"
  else
    printf '0'
  fi
}

# Write /root/.pihole_password + MOTD as soon as the CLI works. Must run before
# any systemctl enable/restart that can hang on retry.
persist_admin_password() {
  local pw
  echo "STEP 3: Persist admin password for MOTD..."
  if ! command -v pihole >/dev/null 2>&1; then
    echo "ERROR: pihole CLI missing; cannot set admin password" >&2
    return 1
  fi
  # Avoid `tr </dev/urandom | head` under pipefail — head closes early → SIGPIPE → ERR.
  pw="$(openssl rand -hex 8)"
  if ! timeout 60 pihole setpassword "${pw}"; then
    echo "ERROR: pihole setpassword failed" >&2
    return 1
  fi
  printf '%s\n' "${pw}" > /root/.pihole_password
  chmod 600 /root/.pihole_password

  if [ -f /var/lib/digitalocean/wireguard-motd.txt ]; then
    if grep -q 'Pi-hole admin password:' /var/lib/digitalocean/wireguard-motd.txt; then
      sed -i "s|^Pi-hole admin password:.*|Pi-hole admin password: ${pw}|" \
        /var/lib/digitalocean/wireguard-motd.txt
    else
      {
        echo
        echo "Pi-hole admin password: ${pw}"
        echo "Reset with: pihole setpassword"
        echo "Admin UI (on VPN): http://pi.hole/admin"
      } >> /var/lib/digitalocean/wireguard-motd.txt
    fi
  fi
  echo "Admin password stored at /root/.pihole_password"
}

finalize_pihole() {
  echo "Finalizing Pi-hole (FTL, gravity, password, remotes)..."
  stop_dns_guardian
  /opt/pi-hole-vpn/00-ensure-host-dns.sh --lock || /opt/pi-hole-vpn/00-ensure-host-dns.sh

  fix_github_remotes

  # Binary + systemd unit must exist before gravity (installer can exit early).
  ensure_ftl_from_cache
  ensure_ftl_unit

  # Password immediately when FTL is already up (retry / installer just started it).
  # Do this BEFORE ensure-wireguard / systemctl enable — those can hang on dbus.
  if timeout 10 systemctl is-active --quiet pihole-FTL 2>/dev/null \
     && command -v pihole >/dev/null 2>&1; then
    persist_admin_password || return 1
  fi

  # FTL Requires= wg-quick@wg0 — ensure VPN is up before enabling/starting FTL
  echo "Ensuring WireGuard is up before FTL..."
  /opt/pi-hole-vpn/ensure-wireguard.sh

  mkdir -p /etc/systemd/system/pihole-FTL.service.d
  timeout 30 systemctl daemon-reload >/dev/null 2>&1 || true

  if ! timeout 10 systemctl is-enabled pihole-FTL >/dev/null 2>&1; then
    echo "Enabling pihole-FTL for boot..."
    if ! timeout 45 systemctl enable pihole-FTL >/dev/null 2>&1; then
      # Only symlink to a unit file that actually exists (no dangling wants/).
      unit_file=""
      for cand in /etc/systemd/system/pihole-FTL.service \
                  /lib/systemd/system/pihole-FTL.service \
                  /usr/lib/systemd/system/pihole-FTL.service; do
        if [ -f "${cand}" ]; then
          unit_file="${cand}"
          break
        fi
      done
      if [ -z "${unit_file}" ]; then
        echo "ERROR: cannot enable pihole-FTL — unit file missing" >&2
        return 1
      fi
      mkdir -p /etc/systemd/system/multi-user.target.wants
      ln -sfn "${unit_file}" \
        /etc/systemd/system/multi-user.target.wants/pihole-FTL.service
    fi
  fi
  start_ftl_required

  # Re-assert VPN-only listening after install
  if [ -f /etc/pihole/pihole.toml.seed ]; then
    # Keep upstream / interface from seed if installer overwrote them
    if command -v pihole-FTL >/dev/null 2>&1; then
      echo "Applying VPN-only DNS settings to FTL..."
      timeout 20 pihole-FTL --config dns.interface wg0 >/dev/null 2>&1 || true
      timeout 20 pihole-FTL --config dns.listeningMode SINGLE >/dev/null 2>&1 || true
      timeout 20 pihole-FTL --config dns.upstreams '[ "127.0.0.1#5335" ]' >/dev/null 2>&1 || true
      timeout 20 pihole-FTL --config dns.dnssec false >/dev/null 2>&1 || true
    fi
  fi

  # Ensure password exists even if FTL was not active in the early fast path.
  if [ ! -f /root/.pihole_password ]; then
    persist_admin_password || return 1
  fi

  # Gravity needs working host DNS (public resolvers), not 127.0.0.1.
  # Fail finalize (so onboot does not mark complete) if blocklists cannot build.
  /opt/pi-hole-vpn/00-ensure-host-dns.sh --lock || /opt/pi-hole-vpn/00-ensure-host-dns.sh
  if [ ! -x /usr/bin/pihole-FTL ]; then
    echo "ERROR: /usr/bin/pihole-FTL missing; cannot run gravity" >&2
    return 1
  fi
  if ! timeout 10 systemctl is-active --quiet pihole-FTL 2>/dev/null; then
    echo "ERROR: pihole-FTL is not active; refusing gravity with a dead DNS service" >&2
    start_ftl_required || return 1
  fi
  if [ ! -x /opt/pihole/gravity.sh ] && ! command -v pihole >/dev/null 2>&1; then
    echo "ERROR: gravity.sh / pihole missing; cannot build blocklists" >&2
    return 1
  fi
  # gravity.sh creates ./listsCache relative to cwd — run from /etc/pihole.
  mkdir -p /etc/pihole

  gcount="$(gravity_domain_count)"
  if [ "${gcount}" -ge 1 ]; then
    # Installer / prior run already built lists — do not rebuild (slow + redundant).
    echo "Gravity already loaded (${gcount} domains) — skipping rebuild"
  else
    # Preflight: system resolver must resolve the default blocklist host.
    /opt/pi-hole-vpn/00-ensure-host-dns.sh --lock || /opt/pi-hole-vpn/00-ensure-host-dns.sh
    if ! timeout 8 getent ahostsv4 raw.githubusercontent.com >/dev/null 2>&1; then
      echo "ERROR: cannot resolve raw.githubusercontent.com via system DNS; refusing gravity" >&2
      return 1
    fi

    echo "Running gravity (blocklists)..."
    if ! (cd /etc/pihole && timeout 600 bash /opt/pihole/gravity.sh --force); then
      echo "WARNING: gravity.sh failed; retrying once via pihole -g..." >&2
      /opt/pi-hole-vpn/00-ensure-host-dns.sh --lock || /opt/pi-hole-vpn/00-ensure-host-dns.sh
      if ! timeout 600 pihole -g; then
        echo "ERROR: gravity failed after retry — blocklists not built" >&2
        return 1
      fi
    fi
    # gravity.sh can exit 0 after a failed list download with 0 domains — fail closed.
    gcount="$(gravity_domain_count)"
    if [ "${gcount}" -lt 1 ]; then
      echo "WARNING: gravity database has ${gcount} domains; retrying pihole -g once..." >&2
      /opt/pi-hole-vpn/00-ensure-host-dns.sh --lock || /opt/pi-hole-vpn/00-ensure-host-dns.sh
      set +e
      timeout 600 pihole -g
      set -e
      gcount="$(gravity_domain_count)"
    fi
    if [ "${gcount}" -lt 1 ]; then
      echo "ERROR: gravity still empty (${gcount} domains) — blocklist download failed" >&2
      return 1
    fi
    echo "Gravity domains loaded: ${gcount}"
  fi

  echo "STEP 4: Append Pi-hole notes to /root/README..."
  touch /root/README
  perl -C -Mutf8 -i -p0e \
    's/^\n+█▀+\n█ UNBOUND.*UNBOUND █\n▄+█\n//sme' \
    /root/README 2>/dev/null || true
  perl -C -Mutf8 -i -p0e \
    's/^\n+█▀+\n█ PIHOLE.*PIHOLE █\n▄+█\n//sme' \
    /root/README
  cat <<EOF >> /root/README


█▀▀▀▀▀▀▀
█ PIHOLE

Pi-hole is the ad block software used. Consider donating at:

                 pi-hole.net/donate
                 ▄▄▄▄▄▄▄▄▄▄▄▄▄▄▄▄▄▄

To access the Pi-hole dashboard, connect to the VPN and visit:

    http://pi.hole/admin

Admin password is also printed in the MOTD and stored at:

    /root/.pihole_password

To set / reset the admin password run:

    pihole setpassword

It is recommended to upgrade at least once a month:

    /opt/update-pi-hole-vpn.sh

PIHOLE █
▄▄▄▄▄▄▄█
EOF

  # Host keeps public DNS; VPN clients use Pi-hole over wg0.
  /opt/pi-hole-vpn/00-ensure-host-dns.sh --unlock >/dev/null 2>&1 || true
  /opt/pi-hole-vpn/00-ensure-host-dns.sh || true

  # Best-effort refresh via start_ftl_required (ensure unit + binary first).
  # Skip restart when already active (avoids stop hang).
  if timeout 10 systemctl is-active --quiet pihole-FTL 2>/dev/null; then
    echo "pihole-FTL active after finalize — skipping post-gravity restart"
  else
    start_ftl_required || {
      echo "WARNING: pihole-FTL not active after finalize; assert will catch this" >&2
      return 0
    }
  fi
}

INSTALL_ROOT=""
if seed_from_cache; then
  INSTALL_ROOT="/etc/.pihole"
elif timeout 5 getent ahostsv4 github.com >/dev/null 2>&1; then
  echo "Cache miss / unusable — cloning Pi-hole ${TAG} from GitHub..."
  rm -rf /etc/.pihole "${WEB_DIR}"
  git clone --depth 1 --branch "${TAG}" https://github.com/pi-hole/pi-hole.git "${tmpdir}/Pi-hole"
  INSTALL_ROOT="${tmpdir}/Pi-hole"
else
  echo "ERROR: no usable Pi-hole cache and github.com does not resolve" >&2
  exit 1
fi

echo "Running unattended installer (this can take several minutes)..."
export DEBIAN_FRONTEND=noninteractive
CI=true
export CI

INSTALL_SH="${INSTALL_ROOT}/automated install/basic-install.sh"
harden_installer_enable "${INSTALL_SH}"
harden_ftl_use_cache "${INSTALL_SH}"
# Confirm DNS before installer (gravity still needs it); FTL binary uses cache.
/opt/pi-hole-vpn/00-ensure-host-dns.sh --lock || /opt/pi-hole-vpn/00-ensure-host-dns.sh
start_dns_guardian

set +e
timeout 1200 bash "${INSTALL_SH}" --unattended
rc=$?
set -e
stop_dns_guardian

# One retry: early FTL metadata failures leave pihole CLI missing; re-harden and
# re-run once so a partial first attempt does not require a manual retry script.
if [ "${rc}" -ne 0 ] && ! command -v pihole >/dev/null 2>&1; then
  echo "WARNING: installer exited ${rc} with pihole CLI missing — re-hardening FTL cache and retrying once" >&2
  /opt/pi-hole-vpn/00-ensure-host-dns.sh --lock || /opt/pi-hole-vpn/00-ensure-host-dns.sh
  harden_installer_enable "${INSTALL_SH}"
  harden_ftl_use_cache "${INSTALL_SH}"
  start_dns_guardian
  set +e
  timeout 1200 bash "${INSTALL_SH}" --unattended
  rc=$?
  set -e
  stop_dns_guardian
fi

if [ "${rc}" -eq 0 ] && command -v pihole >/dev/null 2>&1; then
  finalize_pihole
  echo "Pi-hole installation complete."
  exit 0
fi

# Late failure (e.g. gravity DNS wait / FTL download) but scripts present — finish locally.
# Require pihole CLI; ensure_ftl_from_cache inside finalize installs the binary if needed.
if command -v pihole >/dev/null 2>&1; then
  echo "WARNING: installer exited ${rc}, but Pi-hole is present — completing setup locally" >&2
  # Pre-install FTL from cache before finalize in case unit exists without binary.
  ensure_ftl_from_cache || true
  if [ -x /usr/bin/pihole-FTL ] || [ -f "${CACHE}/pihole-FTL-amd64" ]; then
    finalize_pihole
    echo "Pi-hole installation complete (recovered after installer exit ${rc})."
    exit 0
  fi
fi

echo "ERROR: Pi-hole installer failed (exit ${rc}; pihole=$(command -v pihole || echo missing))" >&2
fix_github_remotes
if [ "${rc}" -eq 0 ]; then
  exit 1
fi
exit "${rc}"
