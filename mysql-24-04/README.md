# MySQL 1-Click

Deploy MySQL with Apache, PHP, and phpMyAdmin on Ubuntu 24.04. MySQL is available on the Droplet for applications and remote clients (port `3306`), and phpMyAdmin provides a browser UI for database administration.

## Getting Started

1. Select the MySQL 1-Click from the DigitalOcean Marketplace
2. Choose a Droplet size and region
3. Create the Droplet
4. Connect to MySQL and/or open phpMyAdmin (see below)

## What's Included

In addition to the package installation, the 1-Click also:

- Enables the UFW firewall to allow SSH (port `22`, rate limited), HTTP (port `80`), HTTPS (port `443`), and MySQL (port `3306`)
- Sets MySQL credentials and creates an `admin` MySQL user for phpMyAdmin logins
- Enables phpMyAdmin under Apache at `/phpmyadmin`
- Preinstalls Certbot to make HTTPS setup easier

## After You Create the Droplet

- SSH in as `root` with the password you set at create time, or with an SSH key if you added one
- Open phpMyAdmin at `http://your-droplet-ip/phpmyadmin`
  - Username: `admin`
  - Password: from `/root/.digitalocean_password` (also shown in the MOTD)
- The MySQL root password is in `/root/.digitalocean_password`
- A default HTML page is at `/var/www/html/index.html` and can be removed or replaced
- MySQL listens on port `3306` (allowed through UFW). Restrict access in UFW or via Trusted Sources / firewall rules if you do not need public MySQL

## Connecting to MySQL

From the Droplet:

```bash
source /root/.digitalocean_password
mysql -uroot -p"$root_mysql_pass"
```

Or as the phpMyAdmin admin user:

```bash
source /root/.digitalocean_password
mysql -uadmin -p"$admin_mysql_pass"
```

From a remote client, use the Droplet IP on port `3306` with a MySQL user allowed for remote hosts. Prefer SSH tunnels or tighter firewall rules instead of exposing `3306` broadly.

## Logging Into phpMyAdmin

1. Visit `http://your-droplet-ip/phpmyadmin`
2. Username: `admin`
3. Password: value of `admin_mysql_pass` from `/root/.digitalocean_password` (or from the welcome MOTD)

## Setting Up SSL with Certbot

Certbot is preinstalled. For a domain certificate with Apache, point DNS A records at the Droplet, then:

```bash
certbot --apache -d example.com -d www.example.com
```

HTTPS on port `443` is already allowed through UFW. After HTTPS works, you can optionally deny plain HTTP:

```bash
ufw delete allow 80/tcp
```

For more detail, see [How to Secure Apache with Let's Encrypt](https://www.digitalocean.com/community/tutorials/how-to-secure-apache-with-let-s-encrypt-on-ubuntu-18-04) or [Certbot's documentation](https://certbot.eff.org/docs/using.html).

## Serving Files

You can serve static files from `/var/www/html` using [SFTP](https://www.digitalocean.com/community/tutorials/how-to-use-sftp-to-securely-transfer-files-with-a-remote-server) or other tools.

## Droplet Summary

- UFW firewall allows SSH (port 22, rate limited), HTTP (port 80), HTTPS (port 443), and MySQL (port 3306)
- phpMyAdmin URL: `http://your-droplet-ip/phpmyadmin`
- phpMyAdmin login user: `admin`
- MySQL / phpMyAdmin passwords: `/root/.digitalocean_password`
- Web root: `/var/www/html`
- Apache config: `/etc/apache2/`
- Certbot is preinstalled for HTTPS setup

## Existing Droplet Remediation (Apache Ownership)

Older MySQL 1-Click images may have left `/etc/apache2` and `/var/log/apache2` owned by `www-data`, which can allow PHP code execution to escalate to root. On an existing Droplet, restore package defaults:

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

- [MySQL 1-Click Quickstart](https://do.co/3lAhrFF)
- [phpMyAdmin 1-Click Quickstart](https://do.co/30ZWR9H)
