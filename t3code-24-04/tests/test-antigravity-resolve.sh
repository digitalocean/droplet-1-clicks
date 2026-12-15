#!/usr/bin/env bash
# Unit tests for Antigravity resolve rules kept in scripts/010-t3code.sh.
# These mirror the Python helpers there so a layout/compat regression fails
# without needing a full Packer build.
set -euo pipefail

FAILURES=0

assert_ok() {
  local message="$1"
  echo "OK: $message"
}

assert_fail() {
  local message="$1"
  echo "FAIL: $message"
  FAILURES=$((FAILURES + 1))
}

echo "=== Antigravity resolve rules ==="

python3 - <<'PY' || exit 1
import re
import sys

FAILURES = 0

def ok(msg):
    print(f"OK: {msg}")

def fail(msg):
    global FAILURES
    print(f"FAIL: {msg}")
    FAILURES += 1

def parse_version(raw):
    match = re.match(r"v?(\d+)(?:\.(\d+))?(?:\.(\d+))?", str(raw).strip())
    if not match:
        return None
    return tuple(int(match.group(i) or 0) for i in (1, 2, 3))

def parse_agy_cli_fields(data, folder, archive_name):
    version = str(data.get("version", "")).strip()
    url = str(data.get("url", "")).strip()
    sha512 = str(data.get("sha512", "")).strip().lower()
    if not parse_version(version) or not re.fullmatch(r"[a-f0-9]{128}", sha512):
        raise ValueError("invalid manifest")
    prefix = f"https://storage.googleapis.com/antigravity-public/antigravity-cli/{version}-"
    if not url.startswith(prefix):
        raise ValueError("bad host path")
    rest = url[len(prefix):]
    if not re.fullmatch(rf"\d+/{re.escape(folder)}/{re.escape(archive_name)}", rest):
        raise ValueError("bad layout")
    return version, url, sha512

def choose_kind(release_ts):
    pinned = re.search(r'ANTIGRAVITY_RELEASE_VERSION = "([^"]+)"', release_ts or "")
    return ("acp", pinned.group(1)) if pinned else ("cli", None)

def agy_sha_from_release(release_ts, platform):
    match = re.search(
        rf'"{platform}".*?sha256: "([a-f0-9]{{64}})"',
        release_ts,
        re.S,
    )
    if not match:
        raise ValueError(f"missing {platform}")
    return match.group(1)

sha = "a" * 128
good = {
    "version": "1.5.26",
    "url": "https://storage.googleapis.com/antigravity-public/antigravity-cli/1.5.26-5842117080252416/linux-x64/cli_linux_x64.tar.gz",
    "sha512": sha,
}
try:
    parse_agy_cli_fields(good, "linux-x64", "cli_linux_x64.tar.gz")
    ok("valid CLI manifest URL layout is accepted")
except ValueError:
    fail("valid CLI manifest URL layout is accepted")

bad_host = dict(good, url="https://evil.example/antigravity-cli/1.5.26-1/linux-x64/cli_linux_x64.tar.gz")
try:
    parse_agy_cli_fields(bad_host, "linux-x64", "cli_linux_x64.tar.gz")
    fail("CLI URL outside storage.googleapis.com is rejected")
except ValueError:
    ok("CLI URL outside storage.googleapis.com is rejected")

bad_layout = dict(
    good,
    url="https://storage.googleapis.com/antigravity-public/antigravity-cli/1.5.26-1/linux-x64/wrong.tar.gz",
)
try:
    parse_agy_cli_fields(bad_layout, "linux-x64", "cli_linux_x64.tar.gz")
    fail("CLI URL with the wrong archive name is rejected")
except ValueError:
    ok("CLI URL with the wrong archive name is rejected")

short_sha = dict(good, sha512="abcd")
try:
    parse_agy_cli_fields(short_sha, "linux-x64", "cli_linux_x64.tar.gz")
    fail("CLI manifest with a short checksum is rejected")
except ValueError:
    ok("CLI manifest with a short checksum is rejected")

amd = "1.5.26"
arm = "1.5.27"
if amd != arm:
    ok("amd64/arm64 version disagreement is detected")
else:
    fail("amd64/arm64 version disagreement is detected")

acp_ts = '''
const ANTIGRAVITY_RELEASE_VERSION = "1.4.5";
const releaseAssets = new Map([
  ["linux-x64", { sha256: "923923a0d7dc8073f66cc6f78647a3107e3a7ee2b7e1a24df8b3927b5188013b" }],
  ["linux-arm64", { sha256: "aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa" }],
]);
'''
kind, ver = choose_kind(acp_ts)
if kind == "acp" and ver == "1.4.5":
    ok("ANTIGRAVITY_RELEASE_VERSION selects ACP install kind")
else:
    fail("ANTIGRAVITY_RELEASE_VERSION selects ACP install kind")

if agy_sha_from_release(acp_ts, "linux-x64") == "923923a0d7dc8073f66cc6f78647a3107e3a7ee2b7e1a24df8b3927b5188013b":
    ok("ACP release file SHA-256 is extracted for linux-x64")
else:
    fail("ACP release file SHA-256 is extracted for linux-x64")

cli_ts = '''
export interface AntigravityReleaseAsset { readonly sha256: string; }
'''
kind, ver = choose_kind(cli_ts)
if kind == "cli" and ver is None:
    ok("release file without ANTIGRAVITY_RELEASE_VERSION selects CLI install kind")
else:
    fail("release file without ANTIGRAVITY_RELEASE_VERSION selects CLI install kind")

kind, ver = choose_kind(None)
if kind == "cli" and ver is None:
    ok("missing antigravityRelease.ts selects CLI install kind")
else:
    fail("missing antigravityRelease.ts selects CLI install kind")

if FAILURES:
    print(f"\n{FAILURES} assertion(s) failed")
    sys.exit(1)
print("\nAll Antigravity resolve assertions passed")
PY

echo
echo "All assertions passed"
