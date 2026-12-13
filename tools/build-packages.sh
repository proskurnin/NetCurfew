#!/bin/sh
# SPDX-License-Identifier: Apache-2.0
#
# Builds luci-app-netcurfew and luci-i18n-netcurfew-ru with the official
# OpenWrt SDK. The packages are architecture-independent, so the x86/64 SDK
# is used for every OpenWrt release.
#
#   tools/build-packages.sh 25.12.5 [outdir]   -> *.apk (OpenWrt 25.12+)
#   tools/build-packages.sh 24.10.5 [outdir]   -> *.ipk (OpenWrt 23.05 / 24.10)
#   tools/build-packages.sh stable|oldstable   -> latest release of that branch
#
# Needs: curl, tar, zstd, make, gcc, g++, git, python3, rsync, gawk, unzip, file.
# Work tree: $WORKDIR (default ./.sdk), reused between runs.
set -eu

VER="${1:?usage: $0 <openwrt-version|stable|oldstable> [outdir]}"
case "$VER" in
	stable|oldstable)
		VER="$(curl -fsSL https://downloads.openwrt.org/.versions.json | python3 -c "import json,sys; print(json.load(sys.stdin)['${VER}_version'])")" ;;
esac
echo "OpenWrt SDK $VER"
REPO="${REPO:-$(cd "$(dirname "$0")/.." && pwd)}"
OUT="${2:-$REPO/dist/packages}"
WORKDIR="${WORKDIR:-$REPO/.sdk}"
BASE="https://downloads.openwrt.org/releases/$VER/targets/x86/64"

mkdir -p "$WORKDIR" "$OUT"
cd "$WORKDIR"

SUMS="$(curl -fsSL "$BASE/sha256sums")"
FILE="$(echo "$SUMS" | grep -o 'openwrt-sdk-[^ ]*\.tar\.\(zst\|xz\)' | head -1)"
[ -n "$FILE" ] || { echo "no SDK for $VER" >&2; exit 1; }
SDK="${FILE%.tar.*}"

if [ ! -d "$SDK" ]; then
	[ -f "$FILE" ] || curl -fSL --retry 3 -o "$FILE" "$BASE/$FILE"
	echo "$SUMS" | grep " \*$FILE\$" | sha256sum -c -
	case "$FILE" in
		*.zst) tar --zstd -xf "$FILE" ;;
		*) tar -xJf "$FILE" ;;
	esac
	rm -f "$FILE"
fi
cd "$SDK"

# Only the feeds the package needs: base (ucode, rpcd, nftables, kmods) and luci.
grep -E '^src-git[^ ]* (--[^ ]+ )*(base|luci) ' feeds.conf.default > feeds.conf
./scripts/feeds update base luci >/dev/null
./scripts/feeds install -a -p base >/dev/null 2>&1
./scripts/feeds install luci-base >/dev/null

rm -rf package/luci-app-netcurfew
mkdir -p package/luci-app-netcurfew
rsync -a --exclude .git --exclude .sdk --exclude dist/packages --exclude site "$REPO/" package/luci-app-netcurfew/

cat >> .config <<EOF
CONFIG_PACKAGE_luci-app-netcurfew=m
CONFIG_PACKAGE_luci-i18n-netcurfew-ru=m
CONFIG_LUCI_LANG_ru=y
EOF
make defconfig >/dev/null
find bin -name '*netcurfew*' -delete 2>/dev/null || true
make -j"$(nproc)" package/luci-app-netcurfew/compile V=s > build.log 2>&1 || { tail -60 build.log; exit 1; }

found=0
for f in $(find bin -type f \( -name 'luci-app-netcurfew*' -o -name 'luci-i18n-netcurfew*' \) \( -name '*.apk' -o -name '*.ipk' \)); do
	cp "$f" "$OUT/"
	echo "built: $OUT/$(basename "$f")"
	found=1
done
[ "$found" = 1 ] || { echo "no packages produced" >&2; exit 1; }
