# Django 1-Click Application

Deploy [Django](https://www.djangoproject.com/) on Ubuntu 24.04 LTS with PostgreSQL, Gunicorn, and Nginx. A sample project is created on first boot so you can open the site and admin UI immediately, then replace or extend it with your own app.

## What is Django?

Django is a high-level Python web framework for building secure, maintainable web applications quickly. This 1-Click gives you a production-oriented stack on a Droplet:

- **Django** — web framework (version pinned in `template.json`)
- **Gunicorn** — WSGI application server
- **Nginx** — reverse proxy and static file serving
- **PostgreSQL** — local database by default
- **Optional Managed Database** — attach DigitalOcean Managed PostgreSQL at create time
- **Certbot** — ready for Let's Encrypt HTTPS
- **UFW** — SSH, HTTP, and HTTPS open by default

## Getting Started

1. Create a Droplet from this 1-Click (512 MB minimum; 1 GB+ recommended for production).
2. Optionally select **Add a Database** to provision Managed PostgreSQL with the Droplet.
3. Wait for first boot to finish. Progress is logged in `/var/log/one_click_setup.log`.
4. Open the sample site at `http://YOUR_DROPLET_IP/` and Django admin at `http://YOUR_DROPLET_IP/admin`.
5. SSH in and read credentials:

```bash
ssh root@YOUR_DROPLET_IP
cat /root/.digitalocean_passwords
```

| Item | Value |
|------|--------|
| Admin URL | `http://YOUR_DROPLET_IP/admin` |
| Username | `django` |
| Password | `DJANGO_USER_PASSWORD` in `/root/.digitalocean_passwords` |
| Project path | `/home/django/django_project` |

### Deploy your code

Clone or upload your app (SFTP works with the `django` user credentials). Reuse `/home/django/django_project` or point Gunicorn (`/etc/systemd/system/gunicorn.service`) and Nginx (`/etc/nginx/sites-enabled/default`) at a new location. Install dependencies, then reload Gunicorn:

```bash
PID=$(systemctl show --value -p MainPID gunicorn.service) && kill -HUP $PID
```

### Optional Managed PostgreSQL

If you chose **Add a Database**, first boot wires Django to the managed cluster and disables local PostgreSQL. Credentials for the app user are in `/root/.digitalocean_passwords` (`DJANGO_POSTGRESS_PASS`). Add the Droplet’s public IP to the database **Trusted Sources** in the [control panel](https://cloud.digitalocean.com/databases) — it is not added automatically.

## Get production-ready

**DEBUG:** New Droplets ship with `DEBUG = False`. If an older Droplet still has `DEBUG = True`, turn it off and reload Gunicorn:

```bash
sed -i 's/^DEBUG = True$/DEBUG = False/' /home/django/django_project/django_project/settings.py
PID=$(systemctl show --value -p MainPID gunicorn.service) && kill -HUP $PID
```

**HTTPS:** Point a domain at the Droplet, then run `certbot --nginx -d example.com -d www.example.com`.

**Firewall:** UFW allows ports 22, 80, and 443 (`ufw status`). You can use a DigitalOcean Cloud Firewall instead if you prefer.

## Software Included

| Software | Description |
|----------|-------------|
| Django | Python web framework (pinned in `template.json`) |
| Gunicorn | WSGI server |
| Nginx | Reverse proxy / static files |
| PostgreSQL | Local database (unless Managed Database is attached) |
| Certbot | Let's Encrypt via Nginx |
| UFW | Host firewall |

## Support

- [Django documentation](https://docs.djangoproject.com/)
- Quickstart: https://do.co/3bY3b67
