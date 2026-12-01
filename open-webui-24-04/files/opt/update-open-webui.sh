#!/bin/sh
set -eu

ENV_FILE=/opt/open-webui.env
IMAGE_FILE=/opt/open-webui.image
TARGET_VERSION="${1:-}"

if [ -z "${TARGET_VERSION}" ]; then
    CURRENT_IMAGE="unknown"
    if [ -f "${IMAGE_FILE}" ]; then
        CURRENT_IMAGE=$(tr -d '[:space:]' < "${IMAGE_FILE}")
    fi
    echo "Current image: ${CURRENT_IMAGE}"
    echo "Usage: $0 <version>"
    echo "Example: $0 0.13.5"
    echo "Note: pass the version without the leading 'v' (GHCR tag is v<version>)."
    exit 1
fi

# Allow callers to pass either 0.13.5 or v0.13.5
case "${TARGET_VERSION}" in
    v*) IMAGE_TAG="${TARGET_VERSION}" ;;
    *) IMAGE_TAG="v${TARGET_VERSION}" ;;
esac
# Strip leading v for application.info
APP_VERSION="${IMAGE_TAG#v}"
IMAGE="ghcr.io/open-webui/open-webui:${IMAGE_TAG}"

if [ ! -f "${ENV_FILE}" ]; then
    echo "ERROR: Missing ${ENV_FILE}" >&2
    exit 1
fi

if ! grep -q '^WEBUI_SECRET_KEY=' "${ENV_FILE}"; then
    echo "ERROR: WEBUI_SECRET_KEY missing from ${ENV_FILE}; refuse to update without a signing key." >&2
    exit 1
fi

echo "Updating Open WebUI to ${IMAGE_TAG}..."
docker pull "${IMAGE}"

# Preserve all keys in ENV_FILE; only refresh the host image pin
umask 022
printf '%s\n' "${IMAGE}" > "${IMAGE_FILE}"
chmod 644 "${IMAGE_FILE}"
chown root:root "${IMAGE_FILE}"
chmod 600 "${ENV_FILE}"
chown root:root "${ENV_FILE}"

docker stop open-webui 2>/dev/null || true
docker rm open-webui 2>/dev/null || true

/opt/start-open-webui.sh

if [ -f /var/lib/digitalocean/application.info ]; then
    if grep -q '^application_version=' /var/lib/digitalocean/application.info; then
        sed -i "s/^application_version=.*/application_version=\"${APP_VERSION}\"/" \
            /var/lib/digitalocean/application.info
    else
        echo "application_version=\"${APP_VERSION}\"" >> /var/lib/digitalocean/application.info
    fi
fi

echo "Open WebUI updated successfully to ${IMAGE_TAG}."
