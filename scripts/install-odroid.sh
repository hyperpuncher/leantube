#!/usr/bin/env bash
set -euo pipefail

profile=${1:-dev}
device=${2:-odroid}
case "$profile" in
dev | release) ;;
*)
	echo 'expected dev or release' >&2
	exit 2
	;;
esac
bin=build/linux-arm64/$profile/leantube
[[ -x "$bin" ]] || {
	echo "missing arm64 binary; run just build arm64 $profile first" >&2
	exit 1
}
stage=$(mktemp -d)
trap 'rm -rf "$stage"' EXIT
sh packaging/linux/install.sh "$stage" leantube "$bin"
rsync -a "$stage/usr/" "$device:.local/"
