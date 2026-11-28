#!/usr/bin/env bash
set -euo pipefail

host_arch=$(uname -m)
default_arch=amd64
if [ "$host_arch" = "aarch64" ]; then default_arch=arm64; fi
arch="${1:-$default_arch}"
out="build/leantube-linux-${arch}"
mkdir -p build

if [ "$arch" = "amd64" ] && [ -z "${SYSROOT:-}" ]; then
	odin build src -out:"$out" -o:speed -source-code-locations:filename -no-rpath -extra-linker-flags:"-s"
	exit 0
fi

if [ "$arch" = "arm64" ] && [ -z "${SYSROOT:-}" ] && [ -z "${ARM64_SYSROOT:-}" ] && [ "$host_arch" = "aarch64" ]; then
	mkdir -p vendor/clay/linux-arm64 build/host-qr
	if [ ! -f vendor/clay/linux-arm64/clay.a ] || [ vendor/clay/clay.h -nt vendor/clay/linux-arm64/clay.a ]; then
		cc -O2 -x c -DCLAY_IMPLEMENTATION -c vendor/clay/clay.h -o vendor/clay/linux-arm64/clay.o
		ar rcs vendor/clay/linux-arm64/clay.a vendor/clay/linux-arm64/clay.o
	fi
	if [ ! -f build/host-qr/qrcodegen.a ] || [ vendor/qrcodegen/qrcodegen.c -nt build/host-qr/qrcodegen.a ]; then
		cc -std=c11 -O2 -c vendor/qrcodegen/qrcodegen.c -o build/host-qr/qrcodegen.o
		ar rcs build/host-qr/qrcodegen.a build/host-qr/qrcodegen.o
	fi
	odin build src -target:linux_arm64 -out:"$out" -o:speed -source-code-locations:filename -no-rpath -extra-linker-flags:"-s"
	exit 0
fi

if [ "$arch" != "arm64" ]; then
	echo "error: unsupported arch '$arch' (use amd64 or arm64)" >&2
	exit 1
fi

SYSROOT="${SYSROOT:-${ARM64_SYSROOT:-$HOME/.cache/arm64-sysroot}}"
if [ ! -d "$SYSROOT/usr/lib" ]; then
	echo "error: missing arm64 sysroot at $SYSROOT (set SYSROOT or sync ~/.cache/arm64-sysroot)" >&2
	exit 1
fi

mkdir -p build/arm64-qr vendor/clay/linux-arm64
cc_flags=(--target=aarch64-unknown-linux-gnu "--sysroot=$SYSROOT" -isystem "$SYSROOT/usr/include")

clay_a="vendor/clay/linux-arm64/clay.a"
if [ ! -f "$clay_a" ] || [ vendor/clay/clay.h -nt "$clay_a" ]; then
	clang "${cc_flags[@]}" -O2 -x c -DCLAY_IMPLEMENTATION -c vendor/clay/clay.h -o vendor/clay/linux-arm64/clay.o
	ar rcs "$clay_a" vendor/clay/linux-arm64/clay.o
fi

qr_a="build/arm64-qr/qrcodegen.a"
if [ ! -f "$qr_a" ] || [ vendor/qrcodegen/qrcodegen.c -nt "$qr_a" ]; then
	clang "${cc_flags[@]}" -O2 -Ivendor/qrcodegen -c vendor/qrcodegen/qrcodegen.c -o build/arm64-qr/qrcodegen.o
	ar rcs "$qr_a" build/arm64-qr/qrcodegen.o
fi

odin build src -target:linux_arm64 -build-mode:obj -out:"${out}.o" -o:speed -source-code-locations:filename
clang "${cc_flags[@]}" -fuse-ld=lld -s \
	"${out}.o" \
	"$clay_a" \
	"$qr_a" \
	-L"$SYSROOT/usr/lib" \
	-lSDL3 -lSDL3_ttf -lSDL3_image -lcurl -lcrypto -lmpv -lm \
	-o "$out"
rm -f "${out}.o"
