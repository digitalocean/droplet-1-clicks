#!/bin/bash
set -euo pipefail

export DEBIAN_FRONTEND=noninteractive

echo "==> Preparing Pi-hole VPN image (packages already installed via Packer)"

# Avoid interactive prompts if iptables-persistent is (re)configured
echo iptables-persistent iptables-persistent/autosave_v4 boolean true | debconf-set-selections
echo iptables-persistent iptables-persistent/autosave_v6 boolean true | debconf-set-selections

# Persist IP forwarding for WireGuard
sysctl --system >/dev/null 2>&1 || true

# Unbound + Pi-hole: prevent openresolv from rewriting resolv.conf (Debian Bullseye+)
if systemctl list-unit-files | grep -q unbound-resolvconf.service; then
  systemctl disable --now unbound-resolvconf.service >/dev/null 2>&1 || true
fi
if [ -f /etc/resolvconf.conf ]; then
  sed -Ei 's/^unbound_conf=/#unbound_conf=/' /etc/resolvconf.conf || true
fi
rm -f /etc/unbound/unbound.conf.d/resolvconf_resolvers.conf

# Enable Unbound at image build (timeout — systemd-sysv-install can hang).
# WireGuard is enabled only after wg0.conf exists on first boot.
timeout 60 systemctl enable unbound || systemctl enable unbound || true
# Do NOT enable wg-quick@wg0 here — no config yet (avoids failed unit at boot)


TAG="v${application_version#v}"
WEB_TAG="v${web_version#v}"
FTL_TAG="v${ftl_version#v}"
CACHE=/var/lib/digitalocean/pihole-cache
echo "==> Baking Pi-hole ${TAG} source cache into ${CACHE}"
rm -rf "${CACHE}"
mkdir -p "${CACHE}"
git clone --depth 1 --branch "${TAG}" --bare \
  https://github.com/pi-hole/pi-hole.git "${CACHE}/pi-hole.git"
# Web UI: prefer explicit web_version (e.g. v6.6.1), then core tag, then default branch.
if git clone --depth 1 --branch "${WEB_TAG}" --bare \
  https://github.com/pi-hole/web.git "${CACHE}/web.git" 2>/dev/null; then
  echo "Baked web UI ${WEB_TAG}"
elif git clone --depth 1 --branch "${TAG}" --bare \
  https://github.com/pi-hole/web.git "${CACHE}/web.git" 2>/dev/null; then
  echo "Baked web UI ${TAG} (web_version tag missing)"
else
  git clone --depth 1 --bare https://github.com/pi-hole/web.git "${CACHE}/web.git"
  echo "WARNING: baked web UI from default branch (no matching tag)" >&2
fi
# Tag checkouts leave HEAD detached; basic-install's `git pull` needs a real
# branch. Force master at the pinned commit in each bare cache.
for bare in "${CACHE}/pi-hole.git" "${CACHE}/web.git"; do
  if [ -d "${bare}" ]; then
    git --git-dir="${bare}" branch -f master HEAD
    git --git-dir="${bare}" symbolic-ref HEAD refs/heads/master
  fi
done
# Bake pinned FTL binary so first-boot does not depend on resolving
# release-assets.githubusercontent.com or api.github.com (common DNS failure).
# Arch assumption: DigitalOcean Marketplace droplets are x86_64 only —
# this image hardcodes pihole-FTL-amd64 (not arm64 / i386).
echo "==> Baking FTL ${FTL_TAG} binary (amd64 / x86_64 only) into ${CACHE}"
FTL_URL="https://github.com/pi-hole/ftl/releases/download/${FTL_TAG}/pihole-FTL-amd64"
curl -fsSL --retry 5 --retry-delay 2 -o "${CACHE}/pihole-FTL-amd64" "${FTL_URL}"
curl -fsSL --retry 5 --retry-delay 2 -o "${CACHE}/pihole-FTL-amd64.sha1" "${FTL_URL}.sha1"
(cd "${CACHE}" && sha1sum --status -c pihole-FTL-amd64.sha1)
chmod 755 "${CACHE}/pihole-FTL-amd64"
printf '%s\n' "${FTL_TAG}" > "${CACHE}/FTL_VERSION"
# Optional macvendor DB used during FTLinstall (best-effort)
curl -fsSL --retry 3 -o "${CACHE}/macvendor.db" "https://ftl.pi-hole.net/macvendor.db" || true

# Record cache metadata for onboot
printf '%s\n' "${TAG}" > "${CACHE}/VERSION"
chmod -R a+rX "${CACHE}"
# Keep FTL binary executable after a+rX
chmod 755 "${CACHE}/pihole-FTL-amd64"

# Helper + first-boot scripts executable
chmod 755 /opt/start-pi-hole-vpn.sh \
          /opt/stop-pi-hole-vpn.sh \
          /opt/restart-pi-hole-vpn.sh \
          /opt/status-pi-hole-vpn.sh \
          /opt/update-pi-hole-vpn.sh \
          /opt/regen-vpn-keys.sh \
          /opt/retry-pi-hole-vpn-setup.sh \
          /opt/live-smoke-pi-hole-vpn.sh \
          /opt/pi-hole-vpn/iface.sh \
          /opt/pi-hole-vpn/00-ensure-host-dns.sh \
          /opt/pi-hole-vpn/assert-stack-healthy.sh \
          /opt/pi-hole-vpn/ensure-wireguard.sh \
          /opt/pi-hole-vpn/sync-application-info.sh \
          /opt/pi-hole-vpn/*.sh \
          /etc/update-motd.d/99-one-click \
          /var/lib/cloud/scripts/per-instance/001_onboot

# Bake base pihole-FTL.service (+ helpers) from the cached core repo so the unit
# exists even if first-boot installer exits before installConfigs. Drop-ins alone
# are not a unit ("Unit pihole-FTL.service could not be found").
# Do NOT systemctl enable here — wg0.conf / pihole.toml arrive on first boot.
mkdir -p /opt/pihole /etc/systemd/system/pihole-FTL.service.d
git --git-dir="${CACHE}/pi-hole.git" show HEAD:advanced/Templates/pihole-FTL.systemd \
  > /etc/systemd/system/pihole-FTL.service
chmod 644 /etc/systemd/system/pihole-FTL.service
git --git-dir="${CACHE}/pi-hole.git" show HEAD:advanced/Templates/pihole-FTL-prestart.sh \
  > /opt/pihole/pihole-FTL-prestart.sh
git --git-dir="${CACHE}/pi-hole.git" show HEAD:advanced/Templates/pihole-FTL-poststop.sh \
  > /opt/pihole/pihole-FTL-poststop.sh
chmod 755 /opt/pihole/pihole-FTL-prestart.sh /opt/pihole/pihole-FTL-poststop.sh
if ! getent group pihole >/dev/null 2>&1; then
  groupadd --system pihole
fi
if ! id -u pihole >/dev/null 2>&1; then
  useradd --system --no-user-group -g pihole \
    -s "$(command -v nologin || echo /usr/sbin/nologin)" pihole
fi
chmod 644 /etc/systemd/system/pihole-FTL.service.d/10-after-wireguard.conf 2>/dev/null || true
# Confirm the unit is loadable (not enabled) before snapshot.
systemctl daemon-reload || true
if ! systemctl cat pihole-FTL >/dev/null 2>&1; then
  echo "ERROR: baked pihole-FTL.service is not visible to systemd" >&2
  exit 1
fi
echo "Baked /etc/systemd/system/pihole-FTL.service from pi-hole cache (not enabled)"

chmod 600 /etc/pihole/pihole.toml.seed 2>/dev/null || true
chmod 644 /etc/unbound/unbound.conf.d/pi-hole.conf \
          /etc/dnsmasq.d/99-edns.conf \
          /etc/sysctl.d/99-wireguard-forwarding.conf \
          /root/README.txt

# Compat symlink used by original Marketplace docs
ln -sfn /opt/regen-vpn-keys.sh /root/regen-vpn-keys.sh

# Seed README for first-boot appenders
if [ ! -f /root/README ]; then
  cp /root/README.txt /root/README
fi

# Record pinned Pi-hole tag for onboot installer
mkdir -p /var/lib/digitalocean
echo "${application_version}" > /var/lib/digitalocean/pihole-target-version
echo "${ftl_version}" > /var/lib/digitalocean/pihole-ftl-version
echo "${web_version}" > /var/lib/digitalocean/pihole-web-version
chmod 644 /var/lib/digitalocean/pihole-target-version \
          /var/lib/digitalocean/pihole-ftl-version \
          /var/lib/digitalocean/pihole-web-version

# Confirm host DNS still healthy after Unbound package presence
/opt/pi-hole-vpn/00-ensure-host-dns.sh || true

echo "==> Pi-hole VPN image prep complete (core ${TAG}, web ${WEB_TAG}, FTL ${FTL_TAG})"
