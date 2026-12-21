#!/bin/sh
set -eu

ENV_FILE=/opt/open-webui.env
IMAGE_FILE=/opt/open-webui.image

if [ ! -f "${ENV_FILE}" ]; then
    echo "ERROR: Missing ${ENV_FILE}" >&2
    exit 1
fi

if [ ! -f "${IMAGE_FILE}" ]; then
    echo "ERROR: Missing ${IMAGE_FILE}" >&2
    exit 1
fi

OPEN_WEBUI_IMAGE=$(tr -d '[:space:]' < "${IMAGE_FILE}")
if [ -z "${OPEN_WEBUI_IMAGE}" ]; then
    echo "ERROR: ${IMAGE_FILE} is empty" >&2
    exit 1
fi

if ! grep -q '^WEBUI_SECRET_KEY=' "${ENV_FILE}"; then
    echo "ERROR: WEBUI_SECRET_KEY is not set in ${ENV_FILE}" >&2
    exit 1
fi

wait_for_docker() {
    i=0
    while [ "$i" -lt 30 ]; do
        if docker info >/dev/null 2>&1; then
            return 0
        fi
        i=$((i + 1))
        sleep 2
    done
    return 1
}

wait_for_http() {
    # Cloud-init "done" should mean the app is reachable for Marketplace smoke.
    j=0
    while [ "$j" -lt 60 ]; do
        code=$(curl -sS -o /dev/null -w '%{http_code}' --max-time 2 http://127.0.0.1:3000/ 2>/dev/null || echo 000)
        case "${code}" in
            200|301|302|307|308) return 0 ;;
        esac
        j=$((j + 1))
        sleep 2
    done
    return 1
}

if ! docker info >/dev/null 2>&1; then
    echo "Waiting for Docker to become ready..."
    if ! wait_for_docker; then
        echo "ERROR: Docker did not become ready within 60s" >&2
        exit 1
    fi
fi

if docker ps -a --format '{{.Names}}' | grep -qx open-webui; then
    echo "Starting existing Open WebUI container..."
    docker start open-webui
else
    echo "Creating Open WebUI container from ${OPEN_WEBUI_IMAGE}..."
    # --env-file is container config only (no OPEN_WEBUI_IMAGE host pin)
    docker run -d -p 3000:8080 \
        --add-host=host.docker.internal:host-gateway \
        -v open-webui:/app/backend/data \
        --env-file "${ENV_FILE}" \
        --name open-webui \
        --restart always \
        "${OPEN_WEBUI_IMAGE}"
fi

echo "Waiting for Open WebUI HTTP on :3000..."
if ! wait_for_http; then
    echo "ERROR: Open WebUI did not become ready on :3000 within 120s" >&2
    docker logs open-webui 2>&1 | tail -n 50 >&2 || true
    exit 1
fi

echo "Open WebUI is running on port 3000."
