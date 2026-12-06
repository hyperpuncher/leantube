#!/bin/sh
set -eu
umask 022
# Debian package: reuses install.sh so binary, desktop entry, icon, and
# licenses stay aligned with the Arch package.
out=${1:?output .deb path required}
version=${2:?package version required}
arch=${3:?Debian architecture required}

case $arch in
amd64 | arm64) ;;
*)
	echo "unsupported Debian architecture: $arch" >&2
	exit 1
	;;
esac

case $version in
[0-9]*[!0-9A-Za-z.+:~-]* | [!0-9]*)
	echo "invalid Debian version: $version" >&2
	exit 1
	;;
esac

stage=$(mktemp -d)
trap 'rm -rf "$stage"' EXIT
chmod 0755 "$stage"

sh packaging/linux/install.sh "$stage" leantube
mkdir -p "$stage/usr/share/doc"
mv "$stage/usr/share/licenses/leantube" "$stage/usr/share/doc/leantube"
mv "$stage/usr/share/doc/leantube/LICENSE" "$stage/usr/share/doc/leantube/copyright"
rmdir "$stage/usr/share/licenses"

size=$(du -sk "$stage" | awk '{print $1}')
mkdir -p "$stage/DEBIAN"
chmod 0755 "$stage/DEBIAN"
cat >"$stage/DEBIAN/control" <<EOF
Package: leantube
Version: $version
Section: video
Priority: optional
Architecture: $arch
Maintainer: hyperpuncher <39203616+hyperpuncher@users.noreply.github.com>
Homepage: https://github.com/hyperpuncher/leantube
Installed-Size: $size
Depends: libc6 (>= 2.34), libcurl4t64 | libcurl4, libmpv2, libsdl3-0, libsdl3-image0, libsdl3-ttf0, zlib1g, hicolor-icon-theme
Description: lightweight native YouTube client for TV and desktop
 Native YouTube client built with Odin, SDL3, Clay, and libmpv.
EOF
chmod 0644 "$stage/DEBIAN/control"

mkdir -p "$(dirname "$out")"
dpkg-deb --root-owner-group -Zxz --build "$stage" "$out"
