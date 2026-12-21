# Lean Superset image. Packer (010-superset.sh) and /opt/update-superset.sh
# pass resolved --build-arg values for the target application_version.
# Building without those args fails (empty digest) — intentional.
#
#   docker build --platform linux/amd64 \
#     --build-arg SUPERSET_DIGEST=sha256:… \
#     --build-arg FLASK_CACHING_VERSION=… \
#     --build-arg PSYCOPG2_BINARY_VERSION=… \
#     -t superset-local:<version> /opt/superset

ARG SUPERSET_DIGEST
FROM apache/superset@${SUPERSET_DIGEST}

ARG FLASK_CACHING_VERSION
ARG PSYCOPG2_BINARY_VERSION

USER root

# Lean official images omit a Postgres driver. Install exact wheels from the
# matching Superset tag and do not resolve newer dependencies.
RUN . /app/.venv/bin/activate && \
    uv pip install --no-cache --no-deps \
      "Flask-Caching==${FLASK_CACHING_VERSION}" \
      "psycopg2-binary==${PSYCOPG2_BINARY_VERSION}"

USER superset

CMD ["/app/docker/entrypoints/run-server.sh"]
