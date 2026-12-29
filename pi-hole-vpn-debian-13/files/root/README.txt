


          IT'S DANGEROUS TO GO ALONE! TAKE THIS.

                            ⚔️


                 !Hello new Pi-hole user!
                 ▄▄▄▄▄▄▄▄▄▄▄▄▄▄▄▄▄▄▄▄▄▄▄▄


Pi-hole is a network-wide ad blocker, typically installed in one's
home network, often, but not always, on a Raspberry Pi. Home lab
operators might configure a VPN into their home network so they
can leverage Pi-hole and other services while they are away.

However, Pi-hole can also be used by running it on a virtual
machine in the cloud. This is particularly useful for folks who
don't operate a home lab, or simply don't want to have a VPN into
their home network.

Operating a Pi-hole server is relatively simple, but there are
some things you should know. See each section below for relevant
information about configuring and managing your server.

Management helpers on this Droplet:
  /opt/status-pi-hole-vpn.sh
  /opt/start-pi-hole-vpn.sh
  /opt/stop-pi-hole-vpn.sh
  /opt/restart-pi-hole-vpn.sh
  /opt/update-pi-hole-vpn.sh
  /opt/regen-vpn-keys.sh [NUM_CLIENTS]
  /opt/retry-pi-hole-vpn-setup.sh

If first-boot failed (MOTD status starts with FAILED, or Pi-hole is
missing), repair without regenerating WireGuard keys:

    /opt/retry-pi-hole-vpn-setup.sh

Progress / logs:

    cat /var/lib/digitalocean/pi-hole-vpn-setup-status
    tail -f /var/log/pi-hole-vpn-onboot.log
