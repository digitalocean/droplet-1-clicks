FROM ruby:{{RUBY_VERSION}}-slim AS build

# Install system dependencies
RUN apt-get update -qq && \
    apt-get install -y build-essential libpq-dev nodejs npm git curl \
                       libyaml-dev pkg-config && \
    apt-get clean && \
    rm -rf /var/lib/apt/lists/*

# Set working directory
WORKDIR /rails

# Copy Gemfile first for better caching
COPY Gemfile Gemfile.lock ./

# Install gems
RUN bundle config --global frozen 1 && \
    bundle install --jobs 4 --retry 3

# Copy application code. master.key is present only in this stage.
COPY . .

# Rewrite credentials.yml.enc only when it is missing or not decryptable with
# this Droplet's key. Keep master.key through assets:precompile (require_master_key).
# Runtime receives RAILS_MASTER_KEY; key is removed before the final stage.
RUN test -s config/master.key && \
    bundle exec ruby regenerate-credentials.rb

# Precompile assets (master.key still present for credentials boot)
RUN SECRET_KEY_BASE=dummy bundle exec rake assets:precompile

# Drop key (and fingerprint) so the final image does not contain them
RUN rm -f config/master.key config/master.key.image-sha256

FROM ruby:{{RUBY_VERSION}}-slim

RUN apt-get update -qq && \
    apt-get install -y build-essential libpq-dev nodejs npm git curl \
                       libyaml-dev pkg-config && \
    apt-get clean && \
    rm -rf /var/lib/apt/lists/*

WORKDIR /rails

COPY --from=build /usr/local/bundle /usr/local/bundle
COPY --from=build /rails /rails

# Create a non-root user
RUN groupadd --gid 1000 rails && \
    useradd --uid 1000 --gid rails --shell /bin/bash --create-home rails && \
    chown -R rails:rails /rails && \
    test ! -e /rails/config/master.key

USER rails

# Expose port
EXPOSE 3000

# Start the server
CMD ["bundle", "exec", "puma", "-C", "config/puma.rb"]