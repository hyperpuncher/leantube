#!/bin/sh
set -eu
out=${1:?output .tar.zst path required}
arch=amd64
if [ "$(uname -m)" = "aarch64" ]; then arch=arm64; fi
bin=${2:-build/leantube-linux-$arch}
mkdir -p "$(dirname "$out")"
tar --zstd -cf "$out" \
	"$bin" \
	app/linux/leantube.desktop \
	app/large-icon.png \
	packaging/linux/install.sh \
	LICENSE \
	app/fonts/OFL.txt \
	app/icons/LICENSE \
	app/licenses/qrcodegen.txt \
	vendor/clay/LICENSE.md
