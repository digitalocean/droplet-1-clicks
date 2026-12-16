#!/bin/bash
# Configure Supabase to use a DigitalOcean Managed PostgreSQL database when
# credentials are provided via Marketplace predeploy (Add a Database).
#
# When DBaaS credentials are present:
#   - Wait until Managed Postgres is reachable (abort on timeout)
#   - Point Supabase .env at Managed Postgres
#   - Remove only the local db service from compose
#   - Fail-fast bootstrap of required roles/schemas/_supabase
#   - Apply local-parity init SQL where Managed PG allows
#   - Enable TLS for auth/storage/realtime (and analytics/Logflare when present)
# When absent, keep the local db container (default).

set -euo pipefail

COMPOSE_DIR="/srv/supabase/supabase/docker"
COMPOSE_FILE="${COMPOSE_DIR}/docker-compose.yml"
ENV_FILE="${COMPOSE_DIR}/.env"
DBAAS_FILE="/root/.digitalocean_dbaas_credentials"
DBAAS_WAIT_SECONDS="${DBAAS_WAIT_SECONDS:-300}"

shell_quote() {
  printf "'"
  printf '%s' "$1" | sed "s/'/'\\\\''/g"
  printf "'"
}

# Write KEY=value for Docker Compose .env (single-quoted so # $ spaces are safe).
update_env_var() {
  local key="$1"
  local value="$2"
  sed -i "/^${key}=/d" "${ENV_FILE}"
  printf '%s=%s\n' "${key}" "$(shell_quote "${value}")" >> "${ENV_FILE}"
}

# Read .env value; strip surrounding single quotes produced by update_env_var.
read_env_var() {
  local key="$1"
  local v
  v=$(sed -n "s/^${key}=//p" "${ENV_FILE}" | tail -n1)
  case "${v}" in
    \'*\')
      v="${v#\'}"
      v="${v%\'}"
      v=$(printf '%s' "${v}" | sed "s/'\\\\''/'/g")
      ;;
  esac
  printf '%s' "${v}"
}

# Idempotent upsert into /root/.digitalocean_passwords (value stored shell-quoted).
upsert_password_var() {
  local key="$1"
  local value="$2"
  local file="${3:-/root/.digitalocean_passwords}"
  touch "${file}"
  sed -i "/^${key}=/d" "${file}"
  printf '%s=%s\n' "${key}" "$(shell_quote "${value}")" >> "${file}"
  chmod 600 "${file}"
}

mark_dbaas_status() {
  local status="$1"
  local err="${2:-}"
  upsert_password_var SUPABASE_DBAAS "${status}"
  if [ -n "${err}" ]; then
    upsert_password_var SUPABASE_DBAAS_ERROR "${err}"
  else
    sed -i '/^SUPABASE_DBAAS_ERROR=/d' /root/.digitalocean_passwords 2>/dev/null || true
  fi
}

dbaas_die() {
  echo "ERROR: $*" >&2
  mark_dbaas_status failed "$*"
  if [ -n "${PG_HOST:-}" ]; then
    upsert_password_var POSTGRES_HOST "${PG_HOST}"
    upsert_password_var POSTGRES_PORT "${PG_PORT:-}"
    upsert_password_var POSTGRES_DB "${PG_DB:-}"
    upsert_password_var POSTGRES_USER "${PG_USER:-}"
  fi
  exit 1
}

# Remove a single top-level Compose service by name (2-space indent).
# Safer than cutting between upstream comment markers (which also deleted vector).
# Re-test whenever application_version / upstream docker-compose.yml layout changes.
remove_compose_service() {
  local service="$1"
  local file="$2"
  local tmp had_vector=0

  if grep -qE "^  ${service}:" "${file}"; then
    :
  else
    echo "NOTE: top-level service '${service}' not present in ${file}; nothing to remove"
    return 0
  fi
  grep -qE '^  vector:' "${file}" && had_vector=1

  tmp=$(mktemp)
  awk -v svc="${service}" '
    BEGIN { skip=0 }
    /^  # Comment out everything below this point if you are using an external Postgres database$/ {
      next
    }
    /^  [a-zA-Z0-9_]+:/ {
      name=$1
      sub(/:.*/, "", name)
      if (name == svc) { skip=1; next }
      skip=0
      print
      next
    }
    /^  #/ {
      skip=0
      print
      next
    }
    skip { next }
    { print }
  ' "${file}" > "${tmp}"

  if grep -qE "^  ${service}:" "${tmp}"; then
    echo "ERROR: failed to remove Compose service '${service}' from ${file}" >&2
    rm -f "${tmp}"
    return 1
  fi
  if [ "${had_vector}" -eq 1 ] && ! grep -qE '^  vector:' "${tmp}"; then
    echo "ERROR: compose edit removed vector while stripping '${service}' — aborting" >&2
    rm -f "${tmp}"
    return 1
  fi
  mv "${tmp}" "${file}"
  echo "Removed local Compose service '${service}' (vector preserved if present)"
}

using_dbaas=false

if [ -f "${DBAAS_FILE}" ] && [ "$(sed -n "s/^db_protocol=\"\(.*\)\"$/\1/p" "${DBAAS_FILE}")" = "postgresql" ]; then
  using_dbaas=true

  PG_HOST=$(sed -n "s/^db_host=\"\(.*\)\"$/\1/p" "${DBAAS_FILE}")
  PG_PORT=$(sed -n "s/^db_port=\"\(.*\)\"$/\1/p" "${DBAAS_FILE}")
  PG_USER=$(sed -n "s/^db_username=\"\(.*\)\"$/\1/p" "${DBAAS_FILE}")
  PG_DB=$(sed -n "s/^db_database=\"\(.*\)\"$/\1/p" "${DBAAS_FILE}")
  PG_PASS=$(sed -n "s/^db_password=\"\(.*\)\"$/\1/p" "${DBAAS_FILE}")
  PG_PASS_SQL=$(printf '%s' "${PG_PASS}" | sed "s/'/''/g")
  JWT_SECRET=$(read_env_var JWT_SECRET)
  JWT_EXPIRY=$(read_env_var JWT_EXPIRY)
  JWT_EXPIRY="${JWT_EXPIRY:-3600}"
  JWT_SECRET_SQL=$(printf '%s' "${JWT_SECRET}" | sed "s/'/''/g")

  echo -e "\nWaiting for your managed database to become available (up to ${DBAAS_WAIT_SECONDS}s)"
  elapsed=0
  until PGPASSWORD="${PG_PASS}" psql \
    "host=${PG_HOST} port=${PG_PORT} user=${PG_USER} dbname=${PG_DB} sslmode=require connect_timeout=5" \
    -c 'SELECT 1' >/dev/null 2>&1; do
    if [ "${elapsed}" -ge "${DBAAS_WAIT_SECONDS}" ]; then
      echo -e "\nERROR: Timed out waiting for Managed Postgres at ${PG_HOST}:${PG_PORT}." >&2
      echo "ERROR: Refusing to rewire Supabase to an unreachable database." >&2
      echo "ERROR: Add this Droplet's public IP under the database Trusted Sources," >&2
      echo "ERROR: then re-run: /var/lib/digitalocean/setup-dbaas.sh" >&2
      dbaas_die "Timed out waiting for Managed Postgres — check Trusted Sources"
    fi
    printf .
    sleep 2
    elapsed=$((elapsed + 2))
  done
  echo -e "\nManaged database available!\n"

  # Any later failure in this DBaaS path marks MOTD as failed (idempotent upsert).
  trap 'rc=$?; mark_dbaas_status failed "DBaaS setup aborted — see /var/log/one_click_setup.log"; [ -n "${PG_HOST:-}" ] && upsert_password_var POSTGRES_HOST "${PG_HOST}"; [ -n "${PG_PORT:-}" ] && upsert_password_var POSTGRES_PORT "${PG_PORT}"; [ -n "${PG_DB:-}" ] && upsert_password_var POSTGRES_DB "${PG_DB}"; [ -n "${PG_USER:-}" ] && upsert_password_var POSTGRES_USER "${PG_USER}"; exit "${rc}"' ERR

  # Point Supabase services at the managed Postgres instance
  update_env_var POSTGRES_HOST "${PG_HOST}"
  update_env_var POSTGRES_PORT "${PG_PORT}"
  update_env_var POSTGRES_DB "${PG_DB}"
  update_env_var POSTGRES_PASSWORD "${PG_PASS}"

  # DO Managed Postgres allows ~25 connections per 1GB RAM, minus 3 reserved
  # for maintenance. Stock Supabase defaults (POOLER_DEFAULT_POOL_SIZE=20 plus
  # PostgREST/Auth/Logflare/…) exhaust a typical Marketplace 1GB DB.
  update_env_var POOLER_DEFAULT_POOL_SIZE "5"
  update_env_var POOLER_MAX_CLIENT_CONN "50"
  update_env_var POOLER_DB_POOL_SIZE "2"

  # Remove depends_on entries that require the local db container
  perl -i -0pe 's/\n[ \t]+db:\n[ \t]+# Disable this if you are using an external Postgres database\n[ \t]+condition: service_healthy//g' "${COMPOSE_FILE}"
  perl -i -0pe 's/\n[ \t]+db:\n[ \t]+condition: service_healthy//g' "${COMPOSE_FILE}"
  # Remove empty depends_on keys left behind
  perl -i -0pe 's/\n(    depends_on:)\n(    [a-z#])/\n$2/g' "${COMPOSE_FILE}"

  if ! remove_compose_service db "${COMPOSE_FILE}"; then
    dbaas_die "Failed to remove local db service from compose while preserving vector"
  fi

  # Require SSL for managed database connection strings in compose
  # Ecto uses ssl=true; libpq URLs use sslmode=require (apply ecto first)
  perl -i -pe 's#(ecto://supabase_admin:\$\{POSTGRES_PASSWORD\}@\$\{POSTGRES_HOST\}:\$\{POSTGRES_PORT\}/_supabase)(?!\?ssl=true)#$1?ssl=true#g' "${COMPOSE_FILE}"
  perl -i -pe 's#((?:postgres|postgresql)://[^[:space:]]+@\$\{POSTGRES_HOST\}:\$\{POSTGRES_PORT\}/(?:\$\{POSTGRES_DB\}|_supabase))(?!\?sslmode=require)#$1?sslmode=require#g' "${COMPOSE_FILE}"

  psql_admin() {
    PGPASSWORD="${PG_PASS}" psql \
      "host=${PG_HOST} port=${PG_PORT} user=${PG_USER} dbname=${PG_DB} sslmode=require" "$@"
  }

  psql_supabase_db() {
    PGPASSWORD="${PG_PASS}" psql \
      "host=${PG_HOST} port=${PG_PORT} user=${PG_USER} dbname=_supabase sslmode=require" "$@"
  }

  echo "Bootstrapping required Supabase roles (fail-fast)..."
  # Create required login roles. BYPASSRLS is attempted but optional on Managed PG
  # (doadmin may lack permission); role existence is mandatory.
  psql_admin -v ON_ERROR_STOP=1 <<SQL
DO \$\$
BEGIN
  IF NOT EXISTS (SELECT FROM pg_roles WHERE rolname = 'postgres') THEN
    CREATE ROLE postgres LOGIN PASSWORD '${PG_PASS_SQL}' CREATEDB CREATEROLE;
  ELSE
    BEGIN
      ALTER ROLE postgres WITH LOGIN PASSWORD '${PG_PASS_SQL}';
    EXCEPTION WHEN insufficient_privilege THEN
      RAISE NOTICE 'skipping ALTER ROLE postgres (insufficient privilege)';
    END;
  END IF;

  IF NOT EXISTS (SELECT FROM pg_roles WHERE rolname = 'authenticator') THEN
    CREATE ROLE authenticator NOINHERIT LOGIN PASSWORD '${PG_PASS_SQL}';
  ELSE
    ALTER ROLE authenticator WITH LOGIN PASSWORD '${PG_PASS_SQL}';
  END IF;

  IF NOT EXISTS (SELECT FROM pg_roles WHERE rolname = 'pgbouncer') THEN
    CREATE ROLE pgbouncer LOGIN PASSWORD '${PG_PASS_SQL}';
  ELSE
    ALTER ROLE pgbouncer WITH LOGIN PASSWORD '${PG_PASS_SQL}';
  END IF;

  IF NOT EXISTS (SELECT FROM pg_roles WHERE rolname = 'supabase_admin') THEN
    BEGIN
      CREATE ROLE supabase_admin LOGIN PASSWORD '${PG_PASS_SQL}' CREATEDB CREATEROLE BYPASSRLS;
    EXCEPTION WHEN OTHERS THEN
      CREATE ROLE supabase_admin LOGIN PASSWORD '${PG_PASS_SQL}' CREATEDB CREATEROLE;
      RAISE NOTICE 'created supabase_admin without BYPASSRLS: %', SQLERRM;
    END;
  ELSE
    ALTER ROLE supabase_admin WITH LOGIN PASSWORD '${PG_PASS_SQL}' CREATEDB CREATEROLE;
  END IF;

  IF NOT EXISTS (SELECT FROM pg_roles WHERE rolname = 'supabase_auth_admin') THEN
    CREATE ROLE supabase_auth_admin LOGIN PASSWORD '${PG_PASS_SQL}';
  ELSE
    ALTER ROLE supabase_auth_admin WITH LOGIN PASSWORD '${PG_PASS_SQL}';
  END IF;

  IF NOT EXISTS (SELECT FROM pg_roles WHERE rolname = 'supabase_storage_admin') THEN
    CREATE ROLE supabase_storage_admin LOGIN PASSWORD '${PG_PASS_SQL}';
  ELSE
    ALTER ROLE supabase_storage_admin WITH LOGIN PASSWORD '${PG_PASS_SQL}';
  END IF;

  IF NOT EXISTS (SELECT FROM pg_roles WHERE rolname = 'supabase_functions_admin') THEN
    CREATE ROLE supabase_functions_admin LOGIN PASSWORD '${PG_PASS_SQL}';
  ELSE
    ALTER ROLE supabase_functions_admin WITH LOGIN PASSWORD '${PG_PASS_SQL}';
  END IF;

  IF NOT EXISTS (SELECT FROM pg_roles WHERE rolname = 'anon') THEN
    CREATE ROLE anon NOLOGIN NOINHERIT;
  END IF;
  IF NOT EXISTS (SELECT FROM pg_roles WHERE rolname = 'authenticated') THEN
    CREATE ROLE authenticated NOLOGIN NOINHERIT;
  END IF;
  IF NOT EXISTS (SELECT FROM pg_roles WHERE rolname = 'service_role') THEN
    BEGIN
      CREATE ROLE service_role NOLOGIN NOINHERIT BYPASSRLS;
    EXCEPTION WHEN OTHERS THEN
      CREATE ROLE service_role NOLOGIN NOINHERIT;
      RAISE NOTICE 'created service_role without BYPASSRLS: %', SQLERRM;
    END;
  END IF;
END
\$\$;

GRANT ALL PRIVILEGES ON DATABASE "${PG_DB}" TO postgres;
GRANT ALL PRIVILEGES ON DATABASE "${PG_DB}" TO supabase_admin;
GRANT ALL PRIVILEGES ON DATABASE "${PG_DB}" TO authenticator;
GRANT ALL PRIVILEGES ON DATABASE "${PG_DB}" TO supabase_auth_admin;
GRANT ALL PRIVILEGES ON DATABASE "${PG_DB}" TO supabase_storage_admin;
GRANT ALL ON SCHEMA public TO postgres, supabase_admin, authenticator, supabase_auth_admin, supabase_storage_admin, anon, authenticated, service_role;
GRANT anon, authenticated, service_role TO authenticator;
GRANT ALL ON SCHEMA public TO anon, authenticated, service_role;
SQL

  echo "Ensuring _supabase database exists..."
  if ! psql_admin -tAc "SELECT 1 FROM pg_database WHERE datname = '_supabase'" | grep -q 1; then
    psql_admin -v ON_ERROR_STOP=1 -c "CREATE DATABASE _supabase OWNER supabase_admin;"
  fi

  echo "Creating required schemas (auth/storage/realtime/…)..."
  psql_admin -v ON_ERROR_STOP=1 <<SQL
CREATE SCHEMA IF NOT EXISTS _realtime AUTHORIZATION supabase_admin;
CREATE SCHEMA IF NOT EXISTS extensions AUTHORIZATION supabase_admin;
CREATE SCHEMA IF NOT EXISTS auth AUTHORIZATION supabase_auth_admin;
CREATE SCHEMA IF NOT EXISTS storage AUTHORIZATION supabase_storage_admin;
CREATE SCHEMA IF NOT EXISTS graphql_public AUTHORIZATION supabase_admin;
CREATE SCHEMA IF NOT EXISTS realtime AUTHORIZATION supabase_admin;
GRANT ALL ON SCHEMA auth TO postgres, supabase_admin, supabase_auth_admin, authenticator;
GRANT ALL ON SCHEMA storage TO postgres, supabase_admin, supabase_storage_admin, authenticator;
GRANT ALL ON SCHEMA graphql_public TO postgres, supabase_admin, authenticator, anon, authenticated, service_role;
GRANT ALL ON SCHEMA realtime TO postgres, supabase_admin, authenticator;
GRANT ALL ON SCHEMA extensions TO postgres, supabase_admin, authenticator;
GRANT ALL ON SCHEMA _realtime TO postgres, supabase_admin;
SQL

  # Local image init equivalents: logs.sql / pooler.sql (_analytics, _supavisor on _supabase)
  psql_supabase_db -v ON_ERROR_STOP=1 <<SQL
CREATE SCHEMA IF NOT EXISTS _analytics AUTHORIZATION supabase_admin;
CREATE SCHEMA IF NOT EXISTS _supavisor AUTHORIZATION supabase_admin;
GRANT ALL ON SCHEMA _analytics TO supabase_admin;
GRANT ALL ON SCHEMA _supavisor TO supabase_admin;
SQL

  # jwt.sql equivalent. Custom GUCs like app.settings.* are often denied for doadmin
  # on Managed Postgres; Auth/Realtime still get JWT from container env — warn, don't abort.
  if [ -z "${JWT_SECRET}" ]; then
    dbaas_die "JWT_SECRET missing from ${ENV_FILE}; run generate-keys before setup-dbaas"
  fi
  if ! psql_admin -v ON_ERROR_STOP=1 \
    -c "ALTER DATABASE \"${PG_DB}\" SET \"app.settings.jwt_secret\" TO '${JWT_SECRET_SQL}';" 2>/tmp/supabase-jwt-guc.err; then
    echo "WARNING: cannot set app.settings.jwt_secret on Managed Postgres (common for doadmin)." >&2
    echo "WARNING: continuing — services use JWT_SECRET from .env. Detail: $(tr '\n' ' ' </tmp/supabase-jwt-guc.err)" >&2
  fi
  if ! psql_admin -v ON_ERROR_STOP=1 \
    -c "ALTER DATABASE \"${PG_DB}\" SET \"app.settings.jwt_exp\" TO '${JWT_EXPIRY}';" 2>/tmp/supabase-jwt-guc.err; then
    echo "WARNING: cannot set app.settings.jwt_exp on Managed Postgres; continuing." >&2
  fi
  rm -f /tmp/supabase-jwt-guc.err

  # Verify required objects exist before continuing
  echo "Verifying required roles and schemas..."
  for role in supabase_admin authenticator supabase_auth_admin supabase_storage_admin \
              anon authenticated service_role pgbouncer; do
    if ! psql_admin -tAc "SELECT 1 FROM pg_roles WHERE rolname = '${role}'" | grep -q 1; then
      dbaas_die "required role missing after bootstrap: ${role}"
    fi
  done
  for schema in auth storage realtime _realtime graphql_public extensions; do
    if ! psql_admin -tAc "SELECT 1 FROM pg_namespace WHERE nspname = '${schema}'" | grep -q 1; then
      dbaas_die "required schema missing after bootstrap: ${schema}"
    fi
  done
  if ! psql_admin -tAc "SELECT 1 FROM pg_database WHERE datname = '_supabase'" | grep -q 1; then
    dbaas_die "database _supabase was not created"
  fi
  for schema in _analytics _supavisor; do
    if ! psql_supabase_db -tAc "SELECT 1 FROM pg_namespace WHERE nspname = '${schema}'" | grep -q 1; then
      dbaas_die "required _supabase schema missing: ${schema}"
    fi
  done

  # roles.sql — sync passwords (local-parity; fail-fast)
  if [ -f "${COMPOSE_DIR}/volumes/db/roles.sql" ]; then
    echo "Applying roles.sql to managed database..."
    PGPASSWORD="${PG_PASS}" POSTGRES_PASSWORD="${PG_PASS}" psql \
      "host=${PG_HOST} port=${PG_PORT} user=${PG_USER} dbname=${PG_DB} sslmode=require" \
      -v ON_ERROR_STOP=1 -f "${COMPOSE_DIR}/volumes/db/roles.sql"
  fi

  # webhooks.sql needs pg_net (often unavailable on Managed PG) — best-effort with warning
  if [ -f "${COMPOSE_DIR}/volumes/db/webhooks.sql" ]; then
    echo "Applying webhooks.sql to managed database (best-effort; needs pg_net)..."
    if ! PGPASSWORD="${PG_PASS}" POSTGRES_PASSWORD="${PG_PASS}" POSTGRES_USER=supabase_admin psql \
      "host=${PG_HOST} port=${PG_PORT} user=${PG_USER} dbname=${PG_DB} sslmode=require" \
      -v ON_ERROR_STOP=1 -f "${COMPOSE_DIR}/volumes/db/webhooks.sql"; then
      echo "WARNING: webhooks.sql failed (pg_net or privileges). Database webhooks may be unavailable." >&2
    fi
  fi

  # Upstream self-host compose dropped analytics/Logflare (gone in v1.26.08+).
  # Only patch/overlay analytics when the base compose still defines that service;
  # inventing a bare analytics: block yields:
  #   service "analytics" has neither an image nor a build context
  HAS_ANALYTICS=0
  if grep -qE '^  analytics:' "${COMPOSE_FILE}"; then
    HAS_ANALYTICS=1
  fi

  ANALYTICS_VOL="${COMPOSE_DIR}/volumes/analytics"
  RUNTIME_EXS="${ANALYTICS_VOL}/runtime.exs"
  VERSION_FILE="${ANALYTICS_VOL}/logflare_version"
  PREPARE="/var/lib/digitalocean/prepare-logflare-ssl.sh"
  LOGFLARE_VER=""

  if [ "${HAS_ANALYTICS}" -eq 1 ]; then
    # Logflare only enables DB SSL when DB_SSL=true AND client cert PEMs exist.
    # DO Managed Postgres uses server TLS without client certs.
    if [ ! -x "${PREPARE}" ]; then
      dbaas_die "missing ${PREPARE}"
    fi
    if ! "${PREPARE}" "${COMPOSE_DIR}"; then
      dbaas_die "Failed to prepare Logflare SSL patch for Managed Postgres — analytics would block Studio/Kong"
    fi
    if [ ! -f "${RUNTIME_EXS}" ]; then
      dbaas_die "Logflare runtime.exs missing after prepare step"
    fi

    # Match top-level analytics service only (not nested depends_on: analytics:).
    LOGFLARE_IMAGE=$(awk '
      /^[[:space:]]{2}analytics:[[:space:]]*$/ { f=1; next }
      f && /^[[:space:]]{2}[a-zA-Z0-9_]+:/ { f=0 }
      f && /^[[:space:]]+image:[[:space:]]*/ { print $2; exit }
    ' "${COMPOSE_FILE}")
    LOGFLARE_IMAGE="${LOGFLARE_IMAGE:-supabase/logflare:1.36.1}"
    LOGFLARE_VER="${LOGFLARE_IMAGE##*:}"
    if [ -f "${VERSION_FILE}" ]; then
      LOGFLARE_VER=$(tr -d '[:space:]' < "${VERSION_FILE}")
    fi
  else
    echo "NOTE: no analytics service in ${COMPOSE_FILE}; skipping Logflare SSL overlay"
  fi

  # Studio concatenates POSTGRES_PASSWORD into a URL without encoding. URI-encode
  # for Studio only (other services use raw POSTGRES_PASSWORD / their own drivers).
  if command -v jq >/dev/null 2>&1; then
    PG_PASS_ENC=$(jq -nr --arg p "${PG_PASS}" '$p|@uri')
  elif command -v python3 >/dev/null 2>&1; then
    PG_PASS_ENC=$(python3 -c 'import urllib.parse,sys; print(urllib.parse.quote(sys.argv[1], safe=""))' "${PG_PASS}")
  else
    dbaas_die "jq or python3 required to URI-encode DB password for Studio connection strings"
  fi
  update_env_var STUDIO_POSTGRES_PASSWORD_URI "${PG_PASS_ENC}"

  # SSL / TLS for services that talk to Managed Postgres outside URL query params.
  # Cap per-service pools so the stack fits small Managed DB plans.
  # Studio must not wait on analytics healthy — otherwise Logflare issues hide Studio.
  # Storage: TLS via compose DATABASE_URL ?sslmode=require (patched above) — do not use
  # NODE_TLS_REJECT_UNAUTHORIZED (process-wide disable).
  #
  # Studio (v1.26.08) builds meta connection strings without sslmode and has no
  # POSTGRES_SSL env yet. Appending ?sslmode=require via POSTGRES_DB makes
  # getConnectionString() produce a TLS URL so Table Editor works on Managed PG.
  # Without this, meta errors lack formattedError and Studio shows a Zod 502-like UI error.
  {
    cat <<EOF
services:
  realtime:
    environment:
      DB_SSL: "true"
  meta:
    environment:
      PGSSLMODE: require
      PG_META_DB_SSL_MODE: require
      # doadmin often cannot ALTER ROLE postgres on Managed PG; use bootstrap role.
      PG_META_DB_USER: supabase_admin
  rest:
    environment:
      PGRST_DB_POOL: "5"
  storage:
    environment:
      PGSSLMODE: require
  auth:
    environment:
      GOTRUE_DB_SSLMODE: require
      GOTRUE_DB_MAX_POOL_SIZE: "5"
EOF
    if [ "${HAS_ANALYTICS}" -eq 1 ]; then
      cat <<EOF
  analytics:
    environment:
      DB_SSL: "true"
      PGSSLMODE: require
      DB_POOL_SIZE: "3"
    volumes:
      - ./volumes/analytics/runtime.exs:/opt/app/rel/logflare/releases/${LOGFLARE_VER}/runtime.exs:ro
EOF
    fi
    # Single studio service block (duplicate keys in one YAML file are unsafe).
    # Upstream compose hardcodes POSTGRES_USER_READ_WRITE=postgres; on Managed PG
    # that role's password is often immutable for doadmin → Studio auth failures.
    # READ_ONLY defaults to supabase_read_only_user (not bootstrapped on DBaaS).
    cat <<EOF
  studio:
    environment:
      POSTGRES_DB: \${POSTGRES_DB}?sslmode=require
      POSTGRES_USER_READ_WRITE: supabase_admin
      POSTGRES_USER_READ_ONLY: supabase_admin
      POSTGRES_PASSWORD: \${STUDIO_POSTGRES_PASSWORD_URI}
EOF
    if [ "${HAS_ANALYTICS}" -eq 1 ]; then
      cat <<EOF
    depends_on:
      analytics:
        condition: service_started
EOF
    fi
  } > "${COMPOSE_DIR}/docker-compose.dbaas.yml"

  # Persist credentials for MOTD / operators (idempotent upserts)
  DATABASE_URL="postgresql://${PG_USER}:${PG_PASS_ENC}@${PG_HOST}:${PG_PORT}/${PG_DB}?sslmode=require"

  mark_dbaas_status true
  upsert_password_var POSTGRES_HOST "${PG_HOST}"
  upsert_password_var POSTGRES_PORT "${PG_PORT}"
  upsert_password_var POSTGRES_DB "${PG_DB}"
  upsert_password_var POSTGRES_USER "${PG_USER}"
  upsert_password_var POSTGRES_PASSWORD "${PG_PASS}"
  upsert_password_var DATABASE_URL "${DATABASE_URL}"

  if ! grep -q '^DATABASE_URL=' /etc/environment 2>/dev/null; then
    echo "DATABASE_URL=$(shell_quote "${DATABASE_URL}")" >> /etc/environment
  else
    sed -i "/^DATABASE_URL=/d" /etc/environment
    echo "DATABASE_URL=$(shell_quote "${DATABASE_URL}")" >> /etc/environment
  fi

  # Start (or recreate) the stack here so Trusted-Sources recovery is one command:
  #   /var/lib/digitalocean/setup-dbaas.sh
  # First-boot onboot also compose-ups; this makes manual re-runs bring Studio online.
  COMPOSE_UP_ARGS=(-f docker-compose.yml)
  if [ ! -f "${COMPOSE_DIR}/docker-compose.override.yml" ]; then
    dbaas_die "missing ${COMPOSE_DIR}/docker-compose.override.yml (MP-9240 localhost binds)"
  fi
  COMPOSE_UP_ARGS+=(-f docker-compose.override.yml)
  COMPOSE_UP_ARGS+=(-f docker-compose.dbaas.yml)
  # --force-recreate: .env POSTGRES_* changes are invisible to already-running
  # containers; without recreate Studio/meta keep host "db" and Table Editor fails.
  echo "Starting Supabase Compose against Managed Postgres..."
  if ! (cd "${COMPOSE_DIR}" && docker compose "${COMPOSE_UP_ARGS[@]}" up -d --force-recreate); then
    dbaas_die "Managed DB configured but docker compose ${COMPOSE_UP_ARGS[*]} up -d --force-recreate failed — check logs"
  fi

  # After Trusted Sources recovery, verify CVE-2026-123007 (ALPN) once Kong is up.
  # First-boot onboot also runs these checks; this covers manual setup-dbaas.sh re-runs.
  KONG_HTTP_PORT="$(sed -n 's/^KONG_HTTP_PORT=//p' "${ENV_FILE}" | tail -n1)"
  KONG_HTTP_PORT="${KONG_HTTP_PORT:-8000}"
  KONG_HTTPS_PORT="$(sed -n 's/^KONG_HTTPS_PORT=//p' "${ENV_FILE}" | tail -n1)"
  KONG_HTTPS_PORT="${KONG_HTTPS_PORT:-8443}"
  kong_ready=0
  for _attempt in $(seq 1 60); do
    if curl -sI --max-time 3 "http://127.0.0.1:${KONG_HTTP_PORT}/" >/dev/null 2>&1; then
      kong_ready=1
      break
    fi
    sleep 5
  done
  if [ "${kong_ready}" -ne 1 ]; then
    dbaas_die "Managed DB configured but Kong not reachable on 127.0.0.1:${KONG_HTTP_PORT} — check compose / Trusted Sources"
  fi
  if [ -f /var/lib/digitalocean/nginx2root-alpn-check.sh ]; then
    # shellcheck source=/dev/null
    . /var/lib/digitalocean/nginx2root-alpn-check.sh
    if ! assert_alpn_no_h2 "Kong HTTPS" 127.0.0.1 "${KONG_HTTPS_PORT}"; then
      dbaas_die "CVE-2026-123007 mitigation failed (Kong still offers HTTP/2 on :${KONG_HTTPS_PORT})"
    fi
    if curl -sI --http2-prior-knowledge "http://127.0.0.1:${KONG_HTTP_PORT}/" 2>/dev/null | head -1 | grep -qi 'HTTP/2'; then
      dbaas_die "CVE-2026-123007 mitigation failed (Kong cleartext HTTP/2 on :${KONG_HTTP_PORT})"
    fi
  fi

  trap - ERR
  echo "Supabase configured to use Managed PostgreSQL at ${PG_HOST}:${PG_PORT}/${PG_DB}"
fi

if [ "${using_dbaas}" = false ]; then
  LOCAL_PG_PASS=$(read_env_var POSTGRES_PASSWORD)
  LOCAL_PG_DB=$(read_env_var POSTGRES_DB)
  LOCAL_PG_DB="${LOCAL_PG_DB:-postgres}"
  mark_dbaas_status false
  upsert_password_var POSTGRES_HOST "db"
  upsert_password_var POSTGRES_PORT "5432"
  upsert_password_var POSTGRES_DB "${LOCAL_PG_DB}"
  upsert_password_var POSTGRES_PASSWORD "${LOCAL_PG_PASS}"
fi
