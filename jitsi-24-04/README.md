# Jitsi 1-Click (Ubuntu 24.04)

Marketplace Droplet image for [Jitsi Meet](https://jitsi.org/). Packages are installed at image build time; domain and Let's Encrypt setup run via `/var/complete-jitsi-setup.sh`.

## First boot

On first boot, `/var/lib/cloud/scripts/per-instance/000-jitsi-rotate-secrets.sh` rotates the Packer-baked TURN shared secret and the `focus` / `jvb` XMPP passwords, re-registers Prosody accounts under `auth.<hostname>`, regenerates self-signed keys, and restarts Prosody, Jicofo, Jitsi Videobridge, coturn, and nginx (MP-9244).

## Domain setup

```bash
bash /var/complete-jitsi-setup.sh
```

Enter a public DNS name that points at the Droplet. The script configures the domain, obtains a Let's Encrypt certificate, rotates credentials again, and registers `focus` / `jvb` under `auth.<your-domain>` (removing build-host accounts).

## Existing Droplet Remediation

Images built before the MP-9244 fix share TURN and XMPP credentials across droplets. On each affected droplet, rotate secrets and re-register Prosody accounts.

### 1. Confirm shared secrets (hash only)

```bash
grep -E '^static-auth-secret=' /etc/turnserver.conf | sha256sum
# focus password (HOCON)
grep -E '^\s*password\s*=' /etc/jitsi/jicofo/jicofo.conf | sha256sum
# jvb password (HOCON)
grep -E '^\s*PASSWORD\s*=' /etc/jitsi/videobridge/jvb.conf | sha256sum
```

Matching hashes across two droplets mean the image is still vulnerable.

### 2. Rotate on this droplet

As root, with the current Jitsi hostname (build host `jitsi.localhost`, or your public domain after setup):

```bash
# Set to your Jitsi hostname (build default is jitsi.localhost).
HOSTNAME=jitsi.localhost
# After domain setup, use your public DNS name instead, for example:
# HOSTNAME=meet.example.com

/var/lib/digitalocean/jitsi-rotate-instance-secrets.sh "$HOSTNAME"
```

If the helper is missing (older image), install the script from this repository's
`jitsi-24-04/files/var/lib/digitalocean/jitsi-rotate-instance-secrets.sh`,
`chmod +x` it, then run the command above.

After domain setup, ensure accounts exist under `auth.<domain>` and remove build-host accounts:

```bash
/var/lib/digitalocean/jitsi-rotate-instance-secrets.sh \
  --old-host jitsi.localhost \
  "$HOSTNAME"
```

Do **not** remove or weaken `denied-peer-ip` lines in `/etc/turnserver.conf`.

### 3. Re-check uniqueness

Repeat the `sha256sum` commands from step 1 on two remediated droplets; hashes must differ. Confirm Prosody accounts:

```bash
ls /var/lib/prosody/auth%2e*/ 2>/dev/null || true
prosodyctl list "$(hostname -f)" 2>/dev/null || true
```

`focus` and `jvb` must exist under `auth.<your-domain>` (not only `auth.jitsi.localhost`).
