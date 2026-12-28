#!/bin/bash
# MP-9318 / CVE-2026-111497: upgrade PyPI brotli in Nod's /opt/yt-dlp venv.
#
# Upstream Dockerfile.workspace installs yt-dlp from workspace-video.txt with
# --require-hashes, which still pins brotli==1.2.0. Append a root RUN that
# upgrades brotli after that install, then restore USER node.
set -euo pipefail

NOD_DIR="${NOD_DIR:-/opt/nod}"
DOCKERFILE="${NOD_DIR}/Dockerfile.workspace"
MARKER="# MP-9318 / CVE-2026-111497"

if [[ ! -f "$DOCKERFILE" ]]; then
  echo "ERROR: missing ${DOCKERFILE}" >&2
  exit 1
fi

if grep -Fq "$MARKER" "$DOCKERFILE"; then
  echo "Nod workspace Dockerfile already patched for brotli CVE-2026-111497."
  exit 0
fi

cat >>"$DOCKERFILE" <<'EOF'

# MP-9318 / CVE-2026-111497: PyPI brotli >= 1.2.1 in /opt/yt-dlp (Brotli decoder OOB write)
USER root
RUN /opt/yt-dlp/bin/pip install --no-cache-dir 'brotli>=1.2.1' \
 && /opt/yt-dlp/bin/python -c "import importlib.metadata as m; v=tuple(int(x) for x in m.version('brotli').split('.')[:3]); assert v >= (1, 2, 1), v; print('brotli', m.version('brotli'), 'ok')"
USER node
EOF

echo "Patched ${DOCKERFILE} to require brotli >= 1.2.1 in /opt/yt-dlp."
