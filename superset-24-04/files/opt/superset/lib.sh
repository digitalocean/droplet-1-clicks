#!/bin/bash

# Resolve Flask-Caching / psycopg2-binary exact pins from apache/superset@<tag>.
# Used by Packer (010-superset.sh) and /opt/update-superset.sh.
# Prints two lines: Flask-Caching version, then psycopg2-binary version.
resolve_python_dep_pins() {
  local tag="$1"
  SUPERSET_TAG="$tag" python3 - <<'PY'
import os, re, sys, urllib.request

tag = os.environ["SUPERSET_TAG"]

def fetch(path: str) -> str:
    url = f"https://raw.githubusercontent.com/apache/superset/{tag}/{path}"
    with urllib.request.urlopen(url, timeout=30) as resp:
        return resp.read().decode()

base_txt = fetch("requirements/base.txt")
pyproject = fetch("pyproject.toml")

fc_m = re.search(r"(?im)^flask-caching==([0-9][^\s#]+)", base_txt)
pg_m = re.search(r"psycopg2-binary==([0-9][^\"'\s,\]]*)", pyproject)
fc = fc_m.group(1) if fc_m else ""
pg = pg_m.group(1) if pg_m else ""
if not fc or not pg:
    missing_fc = fc if fc else "?"
    missing_pg = pg if pg else "?"
    print(
        f"Could not resolve Flask-Caching/psycopg2-binary pins for apache/superset@{tag}",
        file=sys.stderr,
    )
    print(f"  Flask-Caching={missing_fc} psycopg2-binary={missing_pg}", file=sys.stderr)
    sys.exit(1)
print(fc)
print(pg)
PY
}

superset_image() {
  if [[ ! -s /etc/superset/image-ref ]]; then
    echo "Missing /etc/superset/image-ref. Re-run the image install." >&2
    return 1
  fi
  tr -d '[:space:]' < /etc/superset/image-ref
}

superset_run() {
  local image
  image="$(superset_image)"
  docker run --rm \
    --add-host=host.docker.internal:host-gateway \
    --env-file /etc/superset/superset.env \
    -v /var/lib/superset/home:/app/superset_home \
    -v /etc/superset/superset_config.py:/etc/superset/superset_config.py:ro \
    "$image" \
    "$@"
}

postgres_uri() {
  python3 - "$@" <<'PY'
import sys
import urllib.parse

user, password, host, port, database, sslmode = sys.argv[1:7]
auth = urllib.parse.quote(user, safe="") + ":" + urllib.parse.quote(password, safe="")
uri = f"postgresql+psycopg2://{auth}@{host}:{port}/{database}"
if sslmode:
    uri += "?sslmode=" + urllib.parse.quote(sslmode, safe="")
print(uri)
PY
}

chown_superset_home() {
  local uid gid image
  image="$(superset_image)"
  uid="$(docker run --rm --entrypoint /usr/bin/id "$image" -u)"
  gid="$(docker run --rm --entrypoint /usr/bin/id "$image" -g)"
  chown -R "${uid}:${gid}" /var/lib/superset/home
}

ensure_superset_container() {
  if docker container inspect superset >/dev/null 2>&1; then
    return 0
  fi
  if [[ ! -s /etc/superset/superset.env ]]; then
    echo "Superset is not initialized. Run /var/lib/cloud/scripts/per-instance/001_onboot" >&2
    return 1
  fi
  local image
  image="$(superset_image)"
  docker create \
    --name superset \
    --restart no \
    -p 127.0.0.1:8088:8088 \
    --add-host=host.docker.internal:host-gateway \
    --env-file /etc/superset/superset.env \
    -v /var/lib/superset/home:/app/superset_home \
    -v /etc/superset/superset_config.py:/etc/superset/superset_config.py:ro \
    "$image"
}
