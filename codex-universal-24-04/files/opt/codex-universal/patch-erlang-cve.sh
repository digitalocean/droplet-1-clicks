#!/bin/bash
# Reinstall Erlang/OTP with the 2026-12-09 security patch (OTP 27.3.4.21).
# Upstream codex-universal still ships Erlang 27.1.2 via mise.

set -euo pipefail

ERLANG_PATCH_VERSION="27.3.4.21"

version_ge() {
    [ "$(printf '%s\n%s\n' "$1" "$2" | sort -V | head -1)" = "$2" ]
}

echo "Installing patched Erlang/OTP ${ERLANG_PATCH_VERSION} (Dec 9 2026 CVE batch)..."
mise install "erlang@${ERLANG_PATCH_VERSION}"
mise use --global "erlang@${ERLANG_PATCH_VERSION}"
mise alias set erlang 27 "${ERLANG_PATCH_VERSION}" 2>/dev/null || true

erlang_install_root="${HOME}/.local/share/mise/installs/erlang"
if [ -d "${erlang_install_root}" ]; then
    for dir in "${erlang_install_root}"/*; do
        [ -e "${dir}" ] || continue
        ver="$(basename "${dir}")"
        case "${ver}" in
            [0-9]*.[0-9]*)
                if version_ge "${ver}" "${ERLANG_PATCH_VERSION}"; then
                    continue
                fi
                echo "Removing vulnerable Erlang ${ver}..."
                mise uninstall "erlang@${ver}" 2>/dev/null || rm -rf "${dir}"
                ;;
            *)
                # Prefix/alias dirs — drop unless they resolve to a patched build.
                if [ -L "${dir}" ]; then
                    target="$(basename "$(readlink -f "${dir}")")"
                    if version_ge "${target}" "${ERLANG_PATCH_VERSION}"; then
                        continue
                    fi
                fi
                echo "Removing Erlang prefix/alias ${ver}..."
                rm -rf "${dir}"
                ;;
        esac
    done
fi

mise cache clear || true

actual="$(mise current erlang 2>/dev/null || true)"
if [ -z "${actual}" ]; then
    # Highest installed (sort -V), not jq .[0] — install list order is undefined.
    actual="$(mise ls --installed --json erlang 2>/dev/null | jq -r '.[].version // empty' | sort -V | tail -1)"
fi
if [ -z "${actual}" ] || ! version_ge "${actual}" "${ERLANG_PATCH_VERSION}"; then
    echo "ERROR: Erlang ${actual:-none} is below minimum ${ERLANG_PATCH_VERSION}" >&2
    exit 1
fi

echo "  OK: Erlang ${actual} (>= ${ERLANG_PATCH_VERSION})"
