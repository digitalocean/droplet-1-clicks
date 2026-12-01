# phpMyAdmin 1-Click

Deploy phpMyAdmin with Apache, MySQL, and PHP on Ubuntu 24.04. The image installs phpMyAdmin from upstream at a pinned version and configures Apache so you can manage MySQL from the browser.

## Getting Started

1. Select the phpMyAdmin 1-Click from the DigitalOcean Marketplace
2. Choose a Droplet size and region
3. Create the Droplet
4. Open phpMyAdmin in your browser (see below)

## What's Included

In addition to the package installation, the 1-Click also:

- Enables the UFW firewall to allow only SSH (port `22`, rate limited), HTTP (port `80`), and HTTPS (port `443`) access
- Sets MySQL credentials and creates an `admin` MySQL user for phpMyAdmin logins
- Installs phpMyAdmin under `/usr/share/phpmyadmin` and enables the Apache configuration
- Prepares Certbot (venv) for HTTPS, including IP-based certificate support used by this image

## After You Create the Droplet

- SSH in as `root` with the password you set at create time, or with an SSH key if you added one
- Open phpMyAdmin:
  - HTTP: `http://your-droplet-ip/phpmyadmin`
  - HTTPS: `https://your-droplet-ip/phpmyadmin` (when the IP certificate is in place)
- Login username: `admin`
- The phpMyAdmin / MySQL passwords are in `/root/.digitalocean_password` (also shown in the MOTD on first login)
- The MySQL root password is in the same file
- A default HTML page is at `/var/www/html/index.html` and can be removed or replaced

## Logging Into phpMyAdmin

1. Visit `http://your-droplet-ip/phpmyadmin` (or the HTTPS URL)
2. Username: `admin`
3. Password: value of `admin_mysql_pass` from `/root/.digitalocean_password` (or from the welcome MOTD)

Do not commit or share that password file. Rotate credentials if they are exposed.

## Setting Up SSL with Certbot

Certbot is available on this image (see MOTD for the Certbot path, typically under `/opt/certbot-venv/bin/certbot`). Renewal logs for the IP certificate workflow are written to `/var/log/phpmyadmin-certbot.log`.

For a domain certificate with Apache, point DNS A records at the Droplet, then run Certbot for your domain (adjust the binary path if using the venv):

```bash
certbot --apache -d example.com -d www.example.com
```

HTTPS on port `443` is already allowed through UFW. After HTTPS works, you can optionally deny plain HTTP:

```bash
ufw delete allow 80/tcp
```

For more detail, see [How to Secure Apache with Let's Encrypt](https://www.digitalocean.com/community/tutorials/how-to-secure-apache-with-let-s-encrypt-on-ubuntu-18-04) or [Certbot's documentation](https://certbot.eff.org/docs/using.html).

## Serving Files

You can serve static files from `/var/www/html` using [SFTP](https://www.digitalocean.com/community/tutorials/how-to-use-sftp-to-securely-transfer-files-with-a-remote-server) or other tools. phpMyAdmin itself lives under `/usr/share/phpmyadmin`.

## Droplet Summary

- UFW firewall allows SSH (port 22, rate limited), HTTP (port 80), and HTTPS (port 443)
- phpMyAdmin URL: `http://your-droplet-ip/phpmyadmin` (and HTTPS when configured)
- phpMyAdmin login user: `admin`
- MySQL / phpMyAdmin passwords: `/root/.digitalocean_password`
- Web root: `/var/www/html`
- Apache config: `/etc/apache2/`
- Certbot / renewal log: see MOTD (`/opt/certbot-venv/bin/certbot`, `/var/log/phpmyadmin-certbot.log`)

## Existing Droplet Remediation (Apache Ownership)

Older phpMyAdmin 1-Click images may have left `/etc/apache2` and `/var/log/apache2` owned by `www-data`, which can allow PHP code execution to escalate to root. On an existing Droplet, restore package defaults:

```bash
sudo chown -R root:root /etc/apache2
sudo chown -R root:adm /var/log/apache2
```

Verify with:

```bash
stat -c '%U' /etc/apache2/envvars
# expected: root
```

## Additional Resources

- [phpMyAdmin 1-Click Quickstart](https://do.co/30ZWR9H)
- [MySQL 1-Click Quickstart](https://do.co/3lAhrFF)
