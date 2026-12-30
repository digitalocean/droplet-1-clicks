#!/bin/bash
# Build-time checks for Pi-hole VPN image layout / first-boot wiring.
set -euo pipefail

: "${application_version:?application_version must be set}"
: "${ftl_version:?ftl_version must be set}"
: "${web_version:?web_version must be set}"

# Packer uploads this script to /tmp — do not derive paths from $0 / SCRIPT_DIR.
# Only assert files already provisioned onto the image.
require_file() {
  local path=$1
  if [ ! -f "${path}" ]; then
    echo "regression: missing ${path}" >&2
    exit 1
  fi
  printf '%s' "${path}"
}

ONBOOT=$(require_file /var/lib/cloud/scripts/per-instance/001_onboot)
MOTD=$(require_file /etc/update-motd.d/99-one-click)
SEED=$(require_file /etc/pihole/pihole.toml.seed)
UNBOUND_CONF=$(require_file /etc/unbound/unbound.conf.d/pi-hole.conf)
DROPIN=$(require_file /etc/systemd/system/pihole-FTL.service.d/10-after-wireguard.conf)
# Base unit must be baked — drop-in alone yields "Unit pihole-FTL.service could not be found".
FTL_UNIT=$(require_file /etc/systemd/system/pihole-FTL.service)
FTL_PRESTART=$(require_file /opt/pihole/pihole-FTL-prestart.sh)
FTL_POSTSTOP=$(require_file /opt/pihole/pihole-FTL-poststop.sh)
PIHOLE_SH=$(require_file /opt/pi-hole-vpn/03-pihole.sh)
WG_SH=$(require_file /opt/pi-hole-vpn/02-wireguard.sh)
RETRY=$(require_file /opt/retry-pi-hole-vpn-setup.sh)
ASSERT=$(require_file /opt/pi-hole-vpn/assert-stack-healthy.sh)
START=$(require_file /opt/start-pi-hole-vpn.sh)
DNS_SH=$(require_file /opt/pi-hole-vpn/00-ensure-host-dns.sh)

echo "regression: syntax-checking first-boot / helper scripts..."
for f in "${ONBOOT}" "${PIHOLE_SH}" "${WG_SH}" "${RETRY}" "${ASSERT}" \
         "${START}" "${DNS_SH}"; do
  bash -n "${f}"
done
sh -n "${MOTD}"
# Host DNS helper must require system resolver (getent), not dig @1.1.1.1 alone.
grep -q 'raw.githubusercontent.com' "${DNS_SH}"
grep -q 'getent ahostsv4' "${DNS_SH}"
grep -q 'fix_systemd_resolved' "${DNS_SH}"
grep -q 'force_nsswitch_files_dns' "${DNS_SH}"
grep -q 'DNSStubListener=no' "${DNS_SH}"
if grep -n 'Host DNS OK via dig' "${DNS_SH}"; then
  echo "regression: 00-ensure-host-dns.sh must not treat dig @public as success" >&2
  exit 1
fi
# Still must not succeed on dig-only; failure path should keep dig as diagnostics.
grep -q 'dig @1.1.1.1 (bypass check)' "${DNS_SH}"
# Password gen must not use tr|head under pipefail (SIGPIPE aborts finalize).
if grep -n "tr -dc.*urandom.*head -c" "${PIHOLE_SH}"; then
  echo "regression: password gen must not use tr|head under pipefail" >&2
  exit 1
fi
grep -q 'openssl rand' "${PIHOLE_SH}"

echo "regression: checking Pi-hole seed / Unbound / systemd unit + drop-in..."
grep -q 'listeningMode = "SINGLE"' "${SEED}"
grep -q 'interface = "wg0"' "${SEED}"
grep -q '127.0.0.1#5335' "${SEED}"
grep -q 'dnssec = false' "${SEED}"
grep -q 'port: 5335' "${UNBOUND_CONF}"
grep -q 'interface: 127.0.0.1' "${UNBOUND_CONF}"
grep -q 'ExecStart=/usr/bin/pihole-FTL' "${FTL_UNIT}"
grep -q 'User=pihole' "${FTL_UNIT}"
grep -q 'WantedBy=multi-user.target' "${FTL_UNIT}"
# Body checks (filename is not echoed inside the scripts).
grep -q 'chown -R pihole:pihole' "${FTL_PRESTART}"
grep -q '/var/log/pihole' "${FTL_PRESTART}"
grep -q 'FTL.sock\|pihole-FTL.pid' "${FTL_POSTSTOP}"
if ! systemctl cat pihole-FTL >/dev/null 2>&1; then
  echo "regression: systemd cannot cat pihole-FTL (unit not loadable)" >&2
  exit 1
fi
if ! id -u pihole >/dev/null 2>&1; then
  echo "regression: pihole user missing from image (required by FTL unit)" >&2
  exit 1
fi
grep -q 'After=.*wg-quick@wg0.service' "${DROPIN}"
grep -q 'Requires=wg-quick@wg0.service' "${DROPIN}"
# "+" is required: FTL runs as User=pihole; without it, ExecStartPre cannot
# see root-only /etc/wireguard and falsely fails with "missing wg0.conf".
grep -q 'ExecStartPre=+/opt/pi-hole-vpn/ensure-wireguard.sh --prestart' "${DROPIN}"
ENSURE_WG=$(require_file /opt/pi-hole-vpn/ensure-wireguard.sh)
bash -n "${ENSURE_WG}"
grep -q 'multi-user.target.wants/wg-quick@wg0' "${ENSURE_WG}"
grep -q -- '--prestart' "${ENSURE_WG}"
grep -q 'failed to create' "${ENSURE_WG}"
# --prestart must gate on the live interface, not on reading wg0.conf
# (mode 700/600 under User=pihole looks like "missing").
if ! awk '
  /\[ \"\$\{1:-\}\" = \"--prestart\" \]/ { in_pre=1 }
  in_pre && /missing \/etc\/wireguard\/wg0\.conf/ { bad=1 }
  in_pre && /ip link show wg0/ { ok=1 }
  in_pre && /^fi$/ { exit }
  END { exit (ok && !bad) ? 0 : 1 }
' "${ENSURE_WG}"; then
  echo "regression: --prestart must check wg0 via ip link, not require readable wg0.conf" >&2
  exit 1
fi

echo "regression: checking hang / update mitigations in scripts..."
grep -q 'ensure-wireguard' "${WG_SH}"
grep -q 'Prefer public IPv4' "${WG_SH}"
grep -q 'fix_github_remotes' "${PIHOLE_SH}"
grep -q 'seed_repo_from_cache' "${PIHOLE_SH}"
grep -q 'checkout -B master' "${PIHOLE_SH}"
grep -q 'harden_installer_enable' "${PIHOLE_SH}"
grep -q 'command -v pihole' "${PIHOLE_SH}"
grep -q 'start_dns_guardian' "${PIHOLE_SH}"
grep -q 'finalize_pihole' "${PIHOLE_SH}"
grep -q 'ensure-host-dns.sh --lock' "${PIHOLE_SH}"
grep -q 'ensure-wireguard' "${PIHOLE_SH}"
grep -q 'ensure-wireguard' "${START}"
grep -q 'gravity failed after retry' "${PIHOLE_SH}"
grep -q 'Seeded /etc/pihole/pihole.toml' "${PIHOLE_SH}"
# Reseed must not treat baked pihole-FTL.service as "installed".
grep -q '/root/.pihole_password' "${PIHOLE_SH}"
grep -q 'gravity.db' "${PIHOLE_SH}"
if awk '
  /Pre-seed Pi-hole config/ { in_seed=1 }
  in_seed && /^[[:space:]]*#/ { next }
  in_seed && /systemctl cat pihole-FTL/ { bad=1 }
  in_seed && /Seeded \/etc\/pihole\/pihole.toml/ { exit }
  END { exit bad ? 1 : 0 }
' "${PIHOLE_SH}"; then
  :
else
  echo "regression: pihole.toml reseed must not gate on systemctl cat pihole-FTL (unit is Packer-baked)" >&2
  exit 1
fi
grep -q 'restore_nsswitch_from_bak' "${DNS_SH}"
grep -q 'pihole-vpn-bak' "${DNS_SH}"
# Soft-success on gravity runs must not remain (would mark onboot complete with empty lists).
# Allow incidental '|| true' on unrelated lines that merely mention the word gravity (e.g. SQL).
if grep -nE 'pihole -g|gravity\.sh' "${PIHOLE_SH}" | grep -q '|| true'; then
  echo "regression: gravity/pihole -g must not be followed by '|| true' (silent empty blocklists)" >&2
  exit 1
fi
grep -q 'gravity still empty' "${PIHOLE_SH}"
grep -q 'not enabled for boot' "${ASSERT}"
# GitHub remotes must be applied after install, not while seeding from cache.
if ! awk '/seed_repo_from_cache\(/,/^}/ { if ($0 ~ /github.com\/pi-hole\/pi-hole.git/) bad=1 }
          /fix_github_remotes\(/,/^}/ { if ($0 ~ /github.com\/pi-hole\/pi-hole.git/) ok=1 }
          END { exit (ok && !bad) ? 0 : 1 }' "${PIHOLE_SH}"; then
  echo "regression: GitHub remotes must be set in fix_github_remotes after install, not in cache seed" >&2
  exit 1
fi
grep -q 'assert-stack-healthy' "${RETRY}"
grep -q 'assert-stack-healthy' "${ONBOOT}"
grep -q 'timeout .*systemctl start' "${START}"
# start must fail closed on a missing unit (no soft || true hide).
grep -q 'systemctl cat pihole-FTL' "${START}"
grep -q 'could not be found' "${START}"
if grep -n 'systemctl start pihole-FTL' "${START}" | grep -q '|| true'; then
  echo "regression: start-pi-hole-vpn.sh must not soft-fail pihole-FTL start" >&2
  exit 1
fi
grep -q 'retry-pi-hole-vpn-setup' "${MOTD}"

echo "regression: checking Packer-baked Pi-hole cache + version pin..."
CACHE=/var/lib/digitalocean/pihole-cache
TARGET=/var/lib/digitalocean/pihole-target-version
if [ ! -d "${CACHE}/pi-hole.git" ]; then
  echo "regression: missing baked cache ${CACHE}/pi-hole.git (010 must clone it)" >&2
  exit 1
fi
if [ ! -f "${CACHE}/pihole-FTL-amd64" ]; then
  echo "regression: missing baked FTL binary ${CACHE}/pihole-FTL-amd64" >&2
  exit 1
fi
if [ ! -f "${CACHE}/pihole-FTL-amd64.sha1" ]; then
  echo "regression: missing ${CACHE}/pihole-FTL-amd64.sha1" >&2
  exit 1
fi
if ! (cd "${CACHE}" && sha1sum --status -c pihole-FTL-amd64.sha1); then
  echo "regression: FTL binary checksum mismatch" >&2
  exit 1
fi
if [ ! -f "${CACHE}/FTL_VERSION" ]; then
  echo "regression: missing ${CACHE}/FTL_VERSION" >&2
  exit 1
fi
baked_ftl="$(tr -d '[:space:]' < "${CACHE}/FTL_VERSION")"
want_ftl="v${ftl_version#v}"
if [ "${baked_ftl}" != "${want_ftl}" ] && [ "${baked_ftl}" != "${ftl_version}" ]; then
  echo "regression: baked FTL ${baked_ftl} != ftl_version ${ftl_version}" >&2
  exit 1
fi
FTL_PIN=/var/lib/digitalocean/pihole-ftl-version
WEB_PIN=/var/lib/digitalocean/pihole-web-version
if [ ! -f "${FTL_PIN}" ]; then
  echo "regression: missing ${FTL_PIN}" >&2
  exit 1
fi
if [ ! -f "${WEB_PIN}" ]; then
  echo "regression: missing ${WEB_PIN}" >&2
  exit 1
fi
pinned_ftl="$(tr -d '[:space:]' < "${FTL_PIN}")"
pinned_web="$(tr -d '[:space:]' < "${WEB_PIN}")"
if [ "${pinned_ftl}" != "${ftl_version}" ] && [ "${pinned_ftl}" != "v${ftl_version#v}" ]; then
  echo "regression: pinned FTL ${pinned_ftl} != ftl_version ${ftl_version}" >&2
  exit 1
fi
if [ "${pinned_web}" != "${web_version}" ] && [ "${pinned_web}" != "v${web_version#v}" ]; then
  echo "regression: pinned web ${pinned_web} != web_version ${web_version}" >&2
  exit 1
fi
grep -q 'harden_ftl_use_cache' "${PIHOLE_SH}"
grep -q 'ensure_ftl_from_cache' "${PIHOLE_SH}"
grep -q 'ensure_ftl_unit' "${PIHOLE_SH}"
grep -q 'ensure_pihole_user' "${PIHOLE_SH}"
# Already-loadable Packer-baked unit must short-circuit before template lookup.
if ! awk '
  /ensure_ftl_unit\(/ { in_fn=1 }
  in_fn && /systemctl cat pihole-FTL/ { saw_cat=1 }
  in_fn && saw_cat && /return 0/ { ok=1 }
  in_fn && /for cand in/ { exit }
  END { exit ok ? 0 : 1 }
' "${PIHOLE_SH}"; then
  echo "regression: ensure_ftl_unit must early-return when unit already loadable" >&2
  exit 1
fi
# Post-gravity FTL start must go through start_ftl_required (not soft systemctl || true).
grep -q 'active after finalize — skipping post-gravity restart' "${PIHOLE_SH}"
if awk '
  /active after finalize/ { in_post=1 }
  in_post && /start_ftl_required/ { ok=1 }
  in_post && /systemctl start pihole-FTL/ && /\|\| true/ { bad=1 }
  in_post && /^}/ { exit }
  END { exit (ok && !bad) ? 0 : 1 }
' "${PIHOLE_SH}"; then
  :
else
  echo "regression: finalize post-gravity must use start_ftl_required (no soft start)" >&2
  exit 1
fi
grep -q 'pihole-FTL.systemd' "${PIHOLE_SH}"
grep -q 'DO-CACHED-FTL' "${PIHOLE_SH}"
grep -q 'DO-CACHED-FTL-CHECK' "${PIHOLE_SH}"
grep -q 'skipping GitHub release metadata' "${PIHOLE_SH}"
grep -q 'Failed to retrieve latest FTL release metadata' "${PIHOLE_SH}"
grep -q 're-hardening FTL cache and retrying once' "${PIHOLE_SH}"
grep -q 'install -T -m 0755' "${PIHOLE_SH}"
grep -q '/usr/bin/pihole-FTL' "${PIHOLE_SH}"
# Retry must repair a missing unit (not only CLI/binary/password).
grep -q 'systemctl cat pihole-FTL' "${RETRY}"
# FTL cache patch must use perl (apt_packages), not python3.
if grep -n 'harden_ftl_use_cache\|DO-CACHED-FTL\|FTLinstall\|ensure_ftl_from_cache' "${PIHOLE_SH}" | grep -q 'python3'; then
  echo "regression: FTL cache helpers must not use python3 (use perl)" >&2
  exit 1
fi
grep -q 'perl -' "${PIHOLE_SH}"
# Fail-closed when cache exists but FTLinstall / FTLcheckUpdate cannot be patched.
grep -q 'refusing GitHub download fallback' "${PIHOLE_SH}"
grep -q 'FTLcheckUpdate header not found' "${PIHOLE_SH}"
grep -q 'missing baked FTL binary' "${PIHOLE_SH}"
grep -q 'amd64-only image' "${PIHOLE_SH}"
# Gravity must not run without FTL; cwd for listsCache must be /etc/pihole.
grep -q 'cannot run gravity' "${PIHOLE_SH}"
grep -q 'cd /etc/pihole' "${PIHOLE_SH}"
grep -q '/usr/bin/pihole-FTL' "${RETRY}"
# Pre-gravity FTL start must be fail-closed (not soft || true only).
grep -q 'start_ftl_required' "${PIHOLE_SH}"
grep -q 'wait_ftl_active' "${PIHOLE_SH}"
grep -q 'refusing gravity with a dead DNS service' "${PIHOLE_SH}"
grep -q 'already active — skipping restart' "${PIHOLE_SH}"
grep -q 'persist_admin_password' "${PIHOLE_SH}"
grep -q 'timeout 60 pihole setpassword' "${PIHOLE_SH}"
grep -q 'Gravity already loaded' "${PIHOLE_SH}"
grep -q 'Fast path: already up' "${ENSURE_WG}" || grep -q 'WireGuard wg-quick@wg0 is active and enabled' "${ENSURE_WG}"
# ensure-wireguard must timeout is-enabled (can hang on dbus).
grep -q 'timeout 10 systemctl is-enabled' "${ENSURE_WG}"
if awk '
  /finalize_pihole\(/ { in_fn=1 }
  in_fn && /start_ftl_required/ { saw_start=1 }
  in_fn && /Running gravity|Gravity already loaded/ { in_grav=1 }
  in_fn && saw_start && !in_grav && /restart pihole-FTL/ && /\|\| true/ { bad=1 }
  in_fn && /^}/ { exit }
  END { exit bad ? 1 : (saw_start ? 0 : 1) }
' "${PIHOLE_SH}"; then
  :
else
  echo "regression: finalize must call start_ftl_required before gravity (no soft-only FTL start)" >&2
  exit 1
fi
# Admin password must be written before gravity so a gravity DNS failure does
# not leave healthy FTL with no /root/.pihole_password.
if ! awk '
  /finalize_pihole\(/ { in_fn=1 }
  in_fn && /persist_admin_password/ { saw_pw=1 }
  in_fn && /Running gravity|Gravity already loaded/ { in_grav=1; exit }
  END { exit (saw_pw && in_grav) ? 0 : 1 }
' "${PIHOLE_SH}"; then
  echo "regression: finalize must call persist_admin_password before gravity" >&2
  exit 1
fi
# Retry must repair incomplete first-boot (no marker / no gravity.db), not only
# missing password — password-before-gravity can leave FTL up with empty lists.
grep -q 'pi-hole-vpn-initialized\|MARKER' "${RETRY}"
grep -q 'gravity.db' "${RETRY}"
grep -q 'ensure-host-dns.sh --lock' "${RETRY}"
if [ ! -f "${TARGET}" ]; then
  echo "regression: missing ${TARGET}" >&2
  exit 1
fi
pinned="$(tr -d '[:space:]' < "${TARGET}")"
if [ "${pinned}" != "${application_version}" ] && [ "${pinned}" != "v${application_version#v}" ]; then
  echo "regression: pinned ${pinned} != application_version ${application_version}" >&2
  exit 1
fi

echo "regression: checking application.info Marketplace / autoupdate pins..."
APPINFO=/var/lib/digitalocean/application.info
UPDATE=$(require_file /opt/update-pi-hole-vpn.sh)
SYNC=$(require_file /opt/pi-hole-vpn/sync-application-info.sh)
bash -n "${UPDATE}"
bash -n "${SYNC}"
grep -q 'sync-application-info' "${UPDATE}"
grep -q 'sync-application-info' /var/lib/cloud/scripts/per-instance/001_onboot
# Sync must be fail-closed (no soft '|| true') so application.info cannot go stale.
if grep -E 'sync-application-info\.sh.*\|\| true' "${UPDATE}" \
     /var/lib/cloud/scripts/per-instance/001_onboot \
     /opt/retry-pi-hole-vpn-setup.sh 2>/dev/null; then
  echo "regression: sync-application-info.sh must not be followed by '|| true'" >&2
  exit 1
fi
grep -q 'refusing to leave application.info stale' "${SYNC}"
SMOKE=$(require_file /opt/live-smoke-pi-hole-vpn.sh)
bash -n "${SMOKE}"
grep -q 'application_version' "${SMOKE}"
# Live smoke must assert the base unit (drop-in alone is not enough).
grep -q 'pihole-FTL.service unit present' "${SMOKE}"
grep -q 'pihole-FTL.service unit missing' "${SMOKE}"
grep -q 'systemctl cat pihole-FTL' "${SMOKE}"
if [ ! -f "${APPINFO}" ]; then
  echo "regression: missing ${APPINFO} (020-application-tag.sh must run before regression)" >&2
  exit 1
fi
grep -q "^application_version=\"${application_version}\"" "${APPINFO}" \
  || grep -q "^application_version=\"${application_version#v}\"" "${APPINFO}" \
  || {
    echo "regression: application.info application_version mismatch" >&2
    cat "${APPINFO}" >&2
    exit 1
  }
grep -q "^ftl_version=\"${ftl_version}\"" "${APPINFO}" \
  || grep -q "^ftl_version=\"${ftl_version#v}\"" "${APPINFO}" \
  || {
    echo "regression: application.info ftl_version mismatch" >&2
    cat "${APPINFO}" >&2
    exit 1
  }
grep -q "^web_version=\"${web_version}\"" "${APPINFO}" \
  || grep -q "^web_version=\"${web_version#v}\"" "${APPINFO}" \
  || {
    echo "regression: application.info web_version mismatch" >&2
    cat "${APPINFO}" >&2
    exit 1
  }

echo "regression: checking helpers are executable in the image..."
for f in /opt/start-pi-hole-vpn.sh /opt/stop-pi-hole-vpn.sh /opt/retry-pi-hole-vpn-setup.sh \
         /opt/live-smoke-pi-hole-vpn.sh \
         /opt/pi-hole-vpn/assert-stack-healthy.sh /opt/pi-hole-vpn/ensure-wireguard.sh \
         /opt/pi-hole-vpn/sync-application-info.sh \
         /opt/pi-hole-vpn/03-pihole.sh \
         /var/lib/cloud/scripts/per-instance/001_onboot; do
  if [ ! -e "${f}" ]; then
    echo "regression: missing ${f} in image" >&2
    exit 1
  fi
  if [ ! -x "${f}" ]; then
    echo "regression: ${f} is not executable" >&2
    exit 1
  fi
done

if [ ! -f /etc/systemd/system/pihole-FTL.service.d/10-after-wireguard.conf ]; then
  echo "regression: missing pihole-FTL WireGuard ordering drop-in in image" >&2
  exit 1
fi
if [ ! -f /etc/systemd/system/pihole-FTL.service ]; then
  echo "regression: missing baked /etc/systemd/system/pihole-FTL.service" >&2
  exit 1
fi

echo "regression: Pi-hole VPN image checks passed."
