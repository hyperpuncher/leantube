#!/usr/bin/env bash
set -euo pipefail

profile=${1:-dev}
device=${2:-}
id=$(jq -er .id app/appinfo.json)
version=$(jq -er .version app/appinfo.json)
package=build/webos/$profile/${id}_${version}_arm.ipk
[[ -f "$package" ]] || {
	echo "no webOS artifact; run just build webos $profile first" >&2
	exit 1
}
if [[ -n "$device" ]]; then
	ares-install -d "$device" "$package"
else
	ares-install "$package"
fi
