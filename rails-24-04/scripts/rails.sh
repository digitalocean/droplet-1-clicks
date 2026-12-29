#!/bin/bash
set -euo pipefail

MIN_RUBY_VERSION="3.4.13"
NGINX_IMAGE="nginx:1.31.9-alpine"
MIN_NGINX_VERSION="1.31.9"

version_ge() {
    local actual="$1"
    local minimum="$2"
    local lower
    lower=$(printf '%s\n%s\n' "$actual" "$minimum" | sort -V | sed -n '1p')
    [ "$lower" = "$minimum" ]
}

verify_ruby_slim_image() {
    local image="ruby:${ruby_version}-slim"
    echo "Verifying Ruby image ${image} (CVE-2026-132825 / GHSA-34m4-m9fh-gqp5)..."
    docker pull "$image"
    local actual
    actual=$(docker run --rm "$image" ruby -e 'print RUBY_VERSION')
    if ! version_ge "$actual" "$MIN_RUBY_VERSION"; then
        echo "ERROR: Ruby ${actual} in ${image} is below minimum ${MIN_RUBY_VERSION}" >&2
        exit 1
    fi
    echo "Ruby ${actual} meets minimum ${MIN_RUBY_VERSION}"
}

verify_nginx_image() {
    echo "Verifying Nginx image ${NGINX_IMAGE} (CVE-2026-123007 / nginx2root)..."
    docker pull "$NGINX_IMAGE"
    local nginx_banner actual
    nginx_banner=$(docker run --rm "$NGINX_IMAGE" nginx -v 2>&1)
    actual=$(printf '%s\n' "$nginx_banner" | sed -n 's/.*nginx\///p' | sed 's/ .*//')
    if [ -z "$actual" ] || ! version_ge "$actual" "$MIN_NGINX_VERSION"; then
        echo "ERROR: Nginx ${actual:-unknown} is below minimum ${MIN_NGINX_VERSION}" >&2
        exit 1
    fi
    echo "Nginx ${actual} meets minimum ${MIN_NGINX_VERSION}"
}

# Configure firewall for Rails application - but don't enable during build
# DOCKER-USER so published ports honor UFW route rules (MP-9247 / MP-9262)
if [ -x /var/lib/digitalocean/install-ufw-docker-user.sh ]; then
  /var/lib/digitalocean/install-ufw-docker-user.sh
elif [ -f /var/lib/digitalocean/install-ufw-docker-user.sh ]; then
  sh /var/lib/digitalocean/install-ufw-docker-user.sh
else
  echo "ERROR: missing /var/lib/digitalocean/install-ufw-docker-user.sh" >&2
  exit 1
fi

ufw allow 80
ufw allow 443
ufw allow 22/tcp
ufw limit ssh/tcp
# nginx publishes 80/443 via Docker — route allows required under DOCKER-USER
ufw route allow proto tcp from any to any port 80
ufw route allow proto tcp from any to any port 443
# Don't enable UFW during build to avoid SSH lockout
# UFW will be enabled on first boot via systemd service

# Install Docker Compose
curl -L "https://github.com/docker/compose/releases/latest/download/docker-compose-$(uname -s)-$(uname -m)" -o /usr/local/bin/docker-compose
chmod +x /usr/local/bin/docker-compose

# Placeholder secrets only — real values are generated per Droplet on first boot (MP-9250)
PLACEHOLDER="PLACEHOLDER_WILL_BE_REPLACED_ON_FIRST_BOOT"

# Create environment file from template
cd /opt/rails-app
cp env.template .env

# Populate the environment file with placeholders (not real secrets)
sed -i "s/SECRET_KEY_BASE=/SECRET_KEY_BASE=${PLACEHOLDER}/" .env
sed -i "s/POSTGRES_PASSWORD=/POSTGRES_PASSWORD=${PLACEHOLDER}/" .env
sed -i "s|DATABASE_URL=|DATABASE_URL=postgresql://rails:${PLACEHOLDER}@db:5432/rails_production|" .env
chmod 600 .env

# Make scripts executable
chmod +x /opt/rails-app/*.sh

# Ensure onboot script is executable
chmod +x /var/lib/cloud/scripts/per-instance/001_onboot

verify_ruby_slim_image

# Preserve 1-Click Docker assets; rails new --force overwrites Dockerfile and docker-compose.yml.
# Leave Gemfile/Gemfile.lock as rails new writes them so frozen bundle install matches.
cp /opt/rails-app/Dockerfile /tmp/rails-oneclick.Dockerfile
cp /opt/rails-app/regenerate-credentials.rb /tmp/rails-oneclick.regenerate-credentials.rb
cp /opt/rails-app/docker-compose.yml /tmp/rails-oneclick.docker-compose.yml

# Generate Rails application
echo "Generating Rails application..."
if ! docker run --rm -v "/opt/rails-app":/app -w /app ruby:${ruby_version}-slim bash -c "
  apt-get update -qq && apt-get install -y build-essential libpq-dev nodejs npm git curl libyaml-dev pkg-config &&
  gem install rails -v ${application_version} &&
  rails new . --database=postgresql --skip-git --force &&
  echo 'Rails application generated successfully'
"; then
    echo "ERROR: Failed to generate Rails application"
    exit 1
fi

# Restore 1-Click Docker assets after rails new
cp /tmp/rails-oneclick.Dockerfile /opt/rails-app/Dockerfile
cp /tmp/rails-oneclick.regenerate-credentials.rb /opt/rails-app/regenerate-credentials.rb
cp /tmp/rails-oneclick.docker-compose.yml /opt/rails-app/docker-compose.yml

# rails new ignores config/master.key. The first-boot image build must see the
# per-Droplet key so credentials.yml.enc can be rebuilt to match it.
if [ -f /opt/rails-app/.dockerignore ] && ! grep -qx '!/config/master.key' /opt/rails-app/.dockerignore; then
  printf '\n# MP-9250: image build must see the per-Droplet master.key\n!/config/master.key\n' >> /opt/rails-app/.dockerignore
fi

# Fingerprint the image-baked key, then remove it. The published snapshot must
# not contain the shared master.key or credentials.yml.enc (MP-9250). First boot
# treats a missing key as needing a per-Droplet key.
if [ ! -s /opt/rails-app/config/master.key ]; then
  echo "ERROR: rails new did not create config/master.key" >&2
  exit 1
fi
sha256sum /opt/rails-app/config/master.key | awk '{print $1}' > /opt/rails-app/config/master.key.image-sha256
chmod 644 /opt/rails-app/config/master.key.image-sha256
rm -f /opt/rails-app/config/master.key /opt/rails-app/config/credentials.yml.enc

# Copy custom database.yml configuration
cp /opt/rails-app/database.yml /opt/rails-app/config/database.yml

# Update version placeholders in configuration files
echo "Updating version information in configuration files..."

# Update Dockerfile
sed -i "s/{{RUBY_VERSION}}/${ruby_version}/g" /opt/rails-app/Dockerfile

# Update Gemfile
sed -i "s/{{RUBY_VERSION}}/${ruby_version}/g" /opt/rails-app/Gemfile
sed -i "s/{{RAILS_VERSION}}/${application_version}/g" /opt/rails-app/Gemfile

# Update environment template
sed -i "s/Rails 8\.0\.3/Rails ${application_version}/g" /opt/rails-app/env.template

# Update systemd service
sed -i "s/Rails 8\.0\.3/Rails ${application_version}/g" /etc/systemd/system/rails-app.service

# Update MOTD
sed -i "s/{{RAILS_VERSION}}/${application_version}/g" /etc/update-motd.d/99-one-click
sed -i "s/{{RUBY_VERSION}}/${ruby_version}/g" /etc/update-motd.d/99-one-click

# Update onboot script
sed -i "s/{{RAILS_VERSION}}/${application_version}/g" /var/lib/cloud/scripts/per-instance/001_onboot

# Update welcome page
sed -i "s/{{RAILS_VERSION}}/${application_version}/g" /var/lib/digitalocean/index.html
sed -i "s/{{RUBY_VERSION}}/${ruby_version}/g" /var/lib/digitalocean/index.html

# Update loading page
sed -i "s/{{RAILS_VERSION}}/${application_version}/g" /opt/rails-app/loading.html

# Update Gemfile with correct Rails version
sed -i "s/{{RAILS_VERSION}}/${application_version}/g" /opt/rails-app/Gemfile
sed -i "s/{{RUBY_VERSION}}/${ruby_version}/g" /opt/rails-app/Gemfile

# Copy welcome page and documentation to Rails directory
cp /var/lib/digitalocean/index.html /opt/rails-app/public/
cp /var/lib/digitalocean/README.md /opt/rails-app/

# Update README.md in Rails directory with current versions
sed -i "s/{{application_version}}/${application_version}/g" /opt/rails-app/README.md
sed -i "s/{{ruby_version}}/${ruby_version}/g" /opt/rails-app/README.md

# Update Rails configuration for production
# Insert configuration before the final 'end' statement
sed -i '/^end$/i \
\
  # Additional production configuration\
  config.force_ssl = false\
  config.public_file_server.enabled = ENV['"'"'RAILS_SERVE_STATIC_FILES'"'"'].present?\
  config.log_level = :info\
  config.log_tags = [ :request_id ]' /opt/rails-app/config/environments/production.rb

# MP-9250: override load_defaults :json_allow_marshal so leaked keys cannot Marshal-RCE
if grep -q "config.load_defaults" /opt/rails-app/config/application.rb; then
  sed -i '/config.load_defaults/a\    # MP-9250: disable Marshal message deserialization\
    config.active_support.message_serializer = :json' \
    /opt/rails-app/config/application.rb
else
  echo "ERROR: config.load_defaults not found in config/application.rb" >&2
  exit 1
fi

# Set proper ownership for Docker user
chown -R 1000:1000 /opt/rails-app

# Placeholder credentials — replaced with per-Droplet values on first boot (MP-9250)
cat > /root/.digitalocean_passwords << EOF
RAILS_SECRET_KEY_BASE=${PLACEHOLDER}
POSTGRES_PASSWORD=${PLACEHOLDER}
RAILS_MASTER_KEY=${PLACEHOLDER}
EOF
chmod 600 /root/.digitalocean_passwords

# Reload systemd but don't enable service yet (first boot will handle startup)
systemctl daemon-reload

# Don't build or start during Packer build - this will be handled by systemd on first boot
# Pre-pull images to speed up first boot (pinned for CVE fixes)
verify_ruby_slim_image
docker pull postgres:15
verify_nginx_image

echo "Docker images pre-pulled for faster startup"

echo "Rails ${application_version} application setup complete!"
echo "Application is available at http://your-server-ip"
echo ""
echo "Management commands:"
echo "  Start:   /opt/rails-app/start.sh"
echo "  Stop:    /opt/rails-app/stop.sh"
echo "  Restart: /opt/rails-app/restart.sh"
echo "  Logs:    /opt/rails-app/logs.sh"
echo "  Update:  /opt/rails-app/update.sh"
echo ""
echo "Credential placeholders saved to /root/.digitalocean_passwords (rotated on first boot)"