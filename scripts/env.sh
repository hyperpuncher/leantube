#!/usr/bin/env bash
# Sourced by project scripts. Run them from the project root through just.
# Prefer the pinned SDK tools over any global installation.
export PATH="$PWD/node_modules/.bin:$PATH"
: "${WEBOS_TOOLCHAIN:=$PWD/.cache/toolchain}"
WEBOS_TOOLCHAIN=$(realpath -m "$WEBOS_TOOLCHAIN")
export WEBOS_TOOLCHAIN
export WEBOS_SDK="$WEBOS_TOOLCHAIN/sdk"
export WEBOS_ODIN="$WEBOS_TOOLCHAIN/odin/odin"
export WEBOS_PLATFORM="$WEBOS_TOOLCHAIN/platform"
export ANDROID_NDK_VERSION="30.0.16248370"
export ANDROID_PLATFORM_VERSION="37.0"
export ANDROID_BUILD_TOOLS_VERSION="37.0.0"
app_id=$(jq -r .id app/appinfo.json)
app_main=$(jq -r .main app/appinfo.json)
app_version=$(jq -r .version app/appinfo.json)
app_dir="/media/developer/apps/usr/palm/applications/$app_id"
export app_id app_main app_version app_dir
