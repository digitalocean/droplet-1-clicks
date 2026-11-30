# OpenClaw agent sandbox (matches upstream scripts/docker/sandbox/Dockerfile).
# Classic docker.io build (no BuildKit cache mounts) for Marketplace images.
# Pin the Debian base digest (same as openclaw v2026.11.12 upstream) — do not
# float on an unpinned debian:trixie-slim tag.
FROM debian:trixie-slim@sha256:a29215f6a35e51e22adffa17f89e9d2ef06214e64a2bad10d765c46aea49f11f

ENV DEBIAN_FRONTEND=noninteractive

RUN apt-get update \
    && apt-get install -y --no-install-recommends \
        bash \
        ca-certificates \
        curl \
        git \
        jq \
        python3 \
        ripgrep \
    && rm -rf /var/lib/apt/lists/*

RUN useradd --create-home --shell /bin/bash sandbox
USER sandbox
WORKDIR /home/sandbox

CMD ["sleep", "infinity"]
