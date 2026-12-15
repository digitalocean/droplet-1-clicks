# Percona Monitoring and Management

Percona Monitoring and Management (PMM) is an open source database observability, monitoring, and management platform that gives you a single view of performance metrics — from entire database clusters down to individual queries.

Key features:

- Complete visibility of MySQL, PostgreSQL, and MongoDB performance
- Unified dashboard for all your database metrics and query analytics
- Flexible deployment options: on-premises, cloud, or hybrid environments
- Easy setup with just two components: Server and Client

## Getting started after deploying Percona Monitoring and Management

Log in to the PMM web interface at `https://your_droplet_public_ipv4/` with the username `admin` and the password `admin`. You will be prompted to set a different password.

Start monitoring remote MySQL, PostgreSQL or MongoDB instances by navigating to the PMM Add Instance dashboard using the PMM button near the top right of the Home dashboard.

Optionally, you can log in to your PMM droplet with SSH using:

```bash
ssh root@your_droplet_public_ipv4
```

You can allow additional SSH public keys to authenticate to your PMM Droplet from the PMM Settings dashboard within PMM.

The easiest way to add your DigitalOcean MySQL database clusters to PMM is to run the helper script:

```bash
python3 /root/pmm-do.py
```

The script will walk you through monitoring some or all of your MySQL instances with Percona Monitoring and Management.

### Firewall Configuration

UFW is pre-configured with the following ports:

- **22** (SSH) — rate-limited
- **443** (HTTPS / PMM Web UI)

Docker-published ports are filtered via DOCKER-USER. PMM publishes `443:8443`, so the matching `ufw route allow` uses container port **8443**. Extra `-p` / compose publishes need a route allow on the **container** port (or bind `127.0.0.1:<host>:<container>` / use a Cloud Firewall), for example:

```bash
ufw route allow proto tcp from any to any port 3000 comment 'Custom App'
```

Docker API ports **2375/2376** are not opened. Port **80** is not opened — PMM is HTTPS-only.

## Support

- [Percona PMM documentation](https://docs.percona.com/percona-monitoring-and-management/)
- [Percona Community Forum](https://forums.percona.com/)
- [DigitalOcean Community](https://www.digitalocean.com/community)
