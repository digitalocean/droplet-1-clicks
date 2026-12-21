#!/bin/bash
# Build openclaw-sandbox:trixie-slim (required when agents.defaults.sandbox.mode is "all").
# OpenClaw >= ~2026.11 defaults to trixie-slim (not bookworm-slim) and will not
# substitute a plain debian image or an older bookworm tag.
set -euo pipefail

IMAGE_NAME="${OPENCLAW_SANDBOX_IMAGE:-openclaw-sandbox:trixie-slim}"
DOCKERFILE="/opt/openclaw-sandbox/Dockerfile"
BUILD_CTX="/opt/openclaw-sandbox"
FORCE="${OPENCLAW_SANDBOX_FORCE:-0}"

if [ "$FORCE" != "1" ] && docker image inspect "$IMAGE_NAME" >/dev/null 2>&1; then
    echo "Sandbox image already present: ${IMAGE_NAME}"
    exit 0
fi

if [ ! -f "$DOCKERFILE" ]; then
    echo "Missing ${DOCKERFILE}" >&2
    exit 1
fi

# Refuse to tag trixie-slim from a stale bookworm Dockerfile (common when a live
# droplet only receives the updated build script without the matching Dockerfile).
# Accept digest-pinned forms: debian:trixie-slim@sha256:...
if [[ "$IMAGE_NAME" == *trixie* ]] \
    && ! grep -Eq '^FROM[[:space:]]+debian:trixie-slim(@sha256:[0-9a-f]+)?([[:space:]]|$)' "$DOCKERFILE"; then
    echo "❌ Error: ${DOCKERFILE} must use FROM debian:trixie-slim[@sha256:…] for ${IMAGE_NAME}." >&2
    echo "   Update /opt/openclaw-sandbox/Dockerfile together with this build script," >&2
    echo "   then re-run: sudo /opt/build-openclaw-sandbox.sh" >&2
    exit 1
fi

if ! systemctl is-active --quiet docker 2>/dev/null; then
    systemctl start docker
fi

# Use classic builder: DO 1-Click ships docker.io without buildx by default.
# Upstream's packaged builder enables BuildKit + cache mounts; keep this path
# BuildKit-free so first-boot / update always works on Marketplace droplets.
echo "Building sandbox image ${IMAGE_NAME}..."
DOCKER_BUILDKIT=0 docker build -t "$IMAGE_NAME" -f "$DOCKERFILE" "$BUILD_CTX"
docker image inspect "$IMAGE_NAME" >/dev/null
echo "Built ${IMAGE_NAME}"
