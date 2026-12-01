#!/usr/bin/env bash
set -euo pipefail
source scripts/env.sh

ANDROID_SDK_DIR="${ANDROID_SDK_DIR:-$WEBOS_TOOLCHAIN/android-sdk}"
ANDROID_NDK_VERSION="30.0.16248370"
ANDROID_PLATFORM_VERSION="36"
ANDROID_BUILD_TOOLS_VERSION="36.0.0"
ANDROID_NDK_DIR="$ANDROID_SDK_DIR/ndk/$ANDROID_NDK_VERSION"
ANDROID_PLATFORM_DIR="$WEBOS_TOOLCHAIN/android-platform"
ANDROID_ABIS="${ANDROID_ABIS:-arm64-v8a armeabi-v7a}"

mkdir -p "$ANDROID_SDK_DIR"

android_cli=""
if [[ -x /opt/android-sdk/cmdline-tools/latest/bin/android ]]; then
	android_cli="/opt/android-sdk/cmdline-tools/latest/bin/android"
elif command -v android >/dev/null 2>&1; then
	android_cli="$(command -v android)"
fi

install_pkg() {
	local pkg="$1"
	local check_dir="$2"
	if [[ -d "$ANDROID_SDK_DIR/$check_dir" ]]; then
		return 0
	fi
	if [[ -z "$android_cli" ]]; then
		printf 'missing Android SDK package %s and no android CLI found\n' "$pkg" >&2
		exit 1
	fi
	printf 'installing Android SDK package %s...\n' "$pkg"
	yes | "$android_cli" --no-metrics sdk --sdk="$ANDROID_SDK_DIR" install "$pkg"
}

install_pkg "platforms/android-$ANDROID_PLATFORM_VERSION" "platforms/android-$ANDROID_PLATFORM_VERSION"
install_pkg "build-tools/$ANDROID_BUILD_TOOLS_VERSION" "build-tools/$ANDROID_BUILD_TOOLS_VERSION"
install_pkg "ndk/$ANDROID_NDK_VERSION" "ndk/$ANDROID_NDK_VERSION"

if [[ ! -d "$WEBOS_TOOLCHAIN/src/SDL" || ! -d "$WEBOS_TOOLCHAIN/src/SDL_ttf" || ! -d "$WEBOS_TOOLCHAIN/src/SDL_image" ]]; then
	printf 'SDL3 sources missing in %s/src; run just setup first\n' "$WEBOS_TOOLCHAIN" >&2
	exit 1
fi

toolchain_file="$ANDROID_NDK_DIR/build/cmake/android.toolchain.cmake"
jobs="$(nproc)"
ccache_args=()
if command -v ccache >/dev/null 2>&1; then
	export CCACHE_DIR="$WEBOS_TOOLCHAIN/ccache"
	ccache_args=(-DCMAKE_C_COMPILER_LAUNCHER=ccache -DCMAKE_CXX_COMPILER_LAUNCHER=ccache)
fi

for abi in $ANDROID_ABIS; do
	build_dir="$WEBOS_TOOLCHAIN/build/android-$abi"
	out_dir="$ANDROID_PLATFORM_DIR/$abi"
	mkdir -p "$out_dir"
	printf 'building Android native libraries for %s...\n' "$abi"
	cmake -S scripts/platform-android -B "$build_dir" -G Ninja \
		-DCMAKE_TOOLCHAIN_FILE="$toolchain_file" \
		-DANDROID_ABI="$abi" \
		-DANDROID_PLATFORM=android-29 \
		-DANDROID_STL=c++_static \
		-DCMAKE_BUILD_TYPE=Release \
		-DSOURCE_ROOT="$WEBOS_TOOLCHAIN/src" \
		-DPROJECT_ROOT="$PWD" \
		"${ccache_args[@]}"
	cmake --build "$build_dir" --parallel "$jobs"

	cp -L "$build_dir/SDL/libSDL3.so" "$out_dir/libSDL3.so"
	cp -L "$build_dir/SDL_ttf/libSDL3_ttf.so" "$out_dir/libSDL3_ttf.so"
	cp -L "$build_dir/SDL_image/libSDL3_image.so" "$out_dir/libSDL3_image.so"
	"$ANDROID_NDK_DIR/toolchains/llvm/prebuilt/linux-x86_64/bin/llvm-strip" --strip-unneeded \
		"$out_dir/libSDL3.so" "$out_dir/libSDL3_ttf.so" "$out_dir/libSDL3_image.so"
	cp -L "$build_dir/libclay.a" "$out_dir/libclay.a"
	cp -L "$build_dir/libqrcodegen.a" "$out_dir/libqrcodegen.a"
done

printf 'Android native libraries built for: %s\n' "$ANDROID_ABIS"
