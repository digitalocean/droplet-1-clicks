#!/bin/bash
# Bake Ruby 3.4.13 into the derived image (CVE-2026-132825 / ruby2shell) so
# first-boot / setup_universal.sh does not need to download it at runtime.

set -euo pipefail

RUBY_PATCH_VERSION="3.4.13"

version_ge() {
    [ "$(printf '%s\n%s\n' "$1" "$2" | sort -V | head -1)" = "$2" ]
}

echo "Installing Ruby ${RUBY_PATCH_VERSION} into the image (CVE-2026-132825)..."
mise install "ruby@${RUBY_PATCH_VERSION}"
mise use --global "ruby@${RUBY_PATCH_VERSION}"
mise alias set ruby 3.4 "${RUBY_PATCH_VERSION}" 2>/dev/null || true

# Drop older full-version Ruby installs below the floor when present.
ruby_install_root="${HOME}/.local/share/mise/installs/ruby"
if [ -d "${ruby_install_root}" ]; then
    for dir in "${ruby_install_root}"/*; do
        [ -e "${dir}" ] || continue
        ver="$(basename "${dir}")"
        case "${ver}" in
            [0-9]*.[0-9]*.[0-9]*)
                if version_ge "${ver}" "${RUBY_PATCH_VERSION}"; then
                    continue
                fi
                echo "Removing Ruby below floor ${ver}..."
                mise uninstall "ruby@${ver}" 2>/dev/null || rm -rf "${dir}"
                ;;
        esac
    done
fi

mise cache clear || true

actual="$(ruby -e 'print RUBY_VERSION')"
if ! version_ge "${actual}" "${RUBY_PATCH_VERSION}"; then
    echo "ERROR: Ruby ${actual} is below minimum ${RUBY_PATCH_VERSION}" >&2
    exit 1
fi

echo "  OK: Ruby ${actual} (>= ${RUBY_PATCH_VERSION}) baked into image"
