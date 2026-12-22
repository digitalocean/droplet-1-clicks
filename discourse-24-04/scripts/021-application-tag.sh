#!/bin/bash
# Write application.info after UFW. When Packer/autoupdate leaves
# application_version empty or "latest", resolve Hub tag for
# discourse/discourse:latest (build needs Hub API reachability).
set -euo pipefail

HUB_API='https://hub.docker.com/v2/repositories/discourse/discourse/tags'
MAX_PAGES=5
PAGE_SIZE=100

hub_get() {
  local url=$1
  local body
  if ! body=$(curl -fsSL "${url}"); then
    echo "discourse: Hub API unreachable (${url}); cannot pin application_version" >&2
    return 1
  fi
  printf '%s' "${body}"
}

resolve_discourse_version() {
  local latest_json latest_digests tags_json tag page next
  latest_json=$(hub_get "${HUB_API}/latest")
  latest_digests=$(printf '%s' "${latest_json}" | jq -r '
    [.images[]? | select(.digest != null and .digest != "") | .digest] | unique | .[]
  ')
  if [ -z "${latest_digests}" ]; then
    echo "discourse: could not read digests for tag latest" >&2
    return 1
  fi

  tag=""
  page=1
  while [ "${page}" -le "${MAX_PAGES}" ]; do
    tags_json=$(hub_get "${HUB_API}?page_size=${PAGE_SIZE}&ordering=last_updated&page=${page}")
    tag=$(printf '%s' "${tags_json}" | jq -r --arg digests "${latest_digests}" '
      ($digests | split("\n") | map(select(length > 0))) as $want
      | [
          .results[]?
          | select(.name != "latest")
          | select(.name | test("^[0-9]{4}\\.[0-9]+\\.[0-9]+-latest(\\.[0-9]+)?$"))
          | select(
              ([.images[]? | .digest] | map(select(. != null and . != "")) | unique)
              | any(. as $d | $want | index($d))
            )
          | .name
        ][0] // empty
    ')
    if [ -n "${tag}" ] && [ "${tag}" != "null" ]; then
      printf '%s\n' "${tag}"
      return 0
    fi
    next=$(printf '%s' "${tags_json}" | jq -r '.next // empty')
    if [ -z "${next}" ]; then
      break
    fi
    page=$((page + 1))
  done

  echo "discourse: could not resolve a YYYY.M.N-latest tag matching :latest" >&2
  return 1
}

version="${application_version:-}"
if [ -z "${version}" ] || [ "${version}" = "latest" ] || [ "${version}" = "null" ]; then
  version=$(resolve_discourse_version)
fi

build_date=$(date +%Y-%m-%d)
distro="$(lsb_release -s -i)"
distro_release="$(lsb_release -s -r)"
distro_codename="$(lsb_release -s -c)"
distro_arch="$(uname -m)"

mkdir -p /var/lib/digitalocean
cat > /var/lib/digitalocean/application.info <<EOM
application_name="${application_name}"
build_date="${build_date}"
distro="${distro}"
distro_release="${distro_release}"
distro_codename="${distro_codename}"
distro_arch="${distro_arch}"
application_version="${version}"
EOM
