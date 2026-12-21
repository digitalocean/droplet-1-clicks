#!/bin/bash
# Append WireGuard section to /root/README (idempotent).
set -euo pipefail

touch /root/README
perl -C -Mutf8 -i -p0e \
  's/^\n+█▀+\n█ WIREGUARD.*WIREGUARD █\n▄+█\n//sme' \
  /root/README
cat <<EOF >> /root/README


█▀▀▀▀▀▀▀▀▀▀
█ WIREGUARD

WireGuard is the VPN software used. Consider donating at:

                 wireguard.com/donations
                 ▄▄▄▄▄▄▄▄▄▄▄▄▄▄▄▄▄▄▄▄▄▄▄


NB: Client configs use the server's public IPv4 address when available
(broader client compatibility). IPv6 is used only if no public IPv4
address is found. To prefer IPv6, update Endpoint in the client config.


Have multiple clients / users?
Can't scan QR codes on one or more clients?
Need to regenerate keys for any reason?

Run the following script to generate ALL new keys/configs:

    /opt/regen-vpn-keys.sh <NUM_CLIENTS>

e.g.
    /opt/regen-vpn-keys.sh 2

WARNING: All peers (i.e. clients) will need to scan the new QR
         codes or manually enter the new config info.


Why is there more than one QR code per client? Options ...

⇒ DNS Only VPN

  Only the client's DNS traffic is routed over the VPN. This is
  sufficient for Pi-Hole to do its job.

  Client requests will show Carrier / ISP assigned IP. Therefore,
  most sites / services will work normally.

  Benefits: Faster than full VPN, generally works as expected
  Use When: On a trusted network but still need Ad blocking

⇒ Full VPN

  All traffic is routed over the VPN.

  Client requests will show Pi-Hole VPN server IP. Therefore,
  some sites / services might not work or have more captchas.

  Benefits: Increased privacy / security
  Use When: On untrusted networks


But my network blocks port 51820 ... are there other options?

This server will also route the following UDP ports to WireGuard:
• 1194 (OpenVPN): Try this first
• 123  (NTP)    : If 1194 doesn't work, try 123

WIREGUARD █
▄▄▄▄▄▄▄▄▄▄█
EOF
