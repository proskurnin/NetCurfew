#!/bin/sh
# SPDX-License-Identifier: Apache-2.0
#
# Builds the signed package feed from GitHub release assets and uploads it.
#
#   tools/publish-feed.sh [vX.Y.Z|latest]
#
# Layout of the feed (served at https://netcurfew.proskurnin.com/feed/):
#   netcurfew-apk.pem          public key for apk  (/etc/apk/keys/)
#   netcurfew-opkg.pub         public key for opkg (/etc/opkg/keys/<fingerprint>)
#   apk/packages.adb + *.apk   OpenWrt 25.12 and newer
#   ipk/Packages{,.gz,.sig} + *.ipk   OpenWrt 23.05 / 24.10
#   install.sh                 the installer of the same tag (the web server
#                              also serves it as /install.sh)
#   VERSION                    the newest version in the feed
#
# Environment:
#   FEED_KEYS   directory with apk.priv.pem, opkg.sec and the public keys
#               (default ~/.config/netcurfew-feed); never commit the private keys
#   FEED_DEST   rsync destination of the feed directory (required to upload;
#               without it the feed is only built in $FEED_WORK)
#   FEED_WORK   local work tree (default ~/.cache/netcurfew-feed)
#   FEED_KEEP   how many releases to keep in the feed (default 3)
#   DOCKER      docker command (default docker; e.g. "sudo docker")
#
# Signing runs in containers: apk-tools 3 (alpine:edge, `apk mkndx`) for the
# apk index and usign from an OpenWrt rootfs for the opkg index.
set -eu

REPO="${NETCURFEW_REPO:-proskurnin/NetCurfew}"
TAG="${1:-latest}"
KEYS="${FEED_KEYS:-$HOME/.config/netcurfew-feed}"
WORK="${FEED_WORK:-$HOME/.cache/netcurfew-feed}"
KEEP="${FEED_KEEP:-3}"
DOCKER="${DOCKER:-docker}"
HERE="$(cd "$(dirname "$0")" && pwd)"

for f in apk.priv.pem opkg.sec netcurfew-apk.pem netcurfew-opkg.pub; do
	[ -f "$KEYS/$f" ] || { echo "missing $KEYS/$f" >&2; exit 1; }
done

api="https://api.github.com/repos/$REPO/releases"
if [ "$TAG" = latest ]; then rel="$api/latest"; else rel="$api/tags/$TAG"; fi
json="$(curl -fsSL "$rel")"
TAG="$(printf '%s' "$json" | python3 -c 'import json,sys; print(json.load(sys.stdin)["tag_name"])')"
urls="$(printf '%s' "$json" | python3 -c 'import json,sys; [print(a["browser_download_url"]) for a in json.load(sys.stdin)["assets"]]')"
echo "release $TAG"

dl="$WORK/download/$TAG"
mkdir -p "$dl" "$WORK/feed/apk" "$WORK/feed/ipk"
for u in $urls; do
	[ -s "$dl/$(basename "$u")" ] || curl -fsSL -o "$dl/$(basename "$u")" "$u"
done
(cd "$dl" && sha256sum -c --quiet SHA256SUMS)
ls "$dl"/*.apk >/dev/null 2>&1 || { echo "no .apk in $TAG" >&2; exit 1; }
ls "$dl"/*.ipk >/dev/null 2>&1 || { echo "no .ipk in $TAG" >&2; exit 1; }
cp "$dl"/*.apk "$WORK/feed/apk/"
cp "$dl"/*.ipk "$WORK/feed/ipk/"

# keep the newest $KEEP versions of every package
prune() {   # dir ext separator
	for p in $(ls "$1" | grep "\.$2\$" | sed "s/$3[0-9].*//" | sort -u); do
		ls "$1" | grep "^$p$3[0-9]" | sort -V | head -n -"$KEEP" | while read -r old; do rm -f "$1/$old"; done
	done
}
prune "$WORK/feed/apk" apk -
prune "$WORK/feed/ipk" ipk _

# apk index, signed
rm -f "$WORK/feed/apk/packages.adb"
$DOCKER run --rm -v "$WORK/feed/apk:/feed" -v "$KEYS:/keys:ro" alpine:edge sh -c \
	'cd /feed && apk mkndx --allow-untrusted --sign-key /keys/apk.priv.pem --output packages.adb *.apk && chown '"$(id -u):$(id -g)"' packages.adb'

# opkg index, signed
rm -f "$WORK/feed/ipk/Packages" "$WORK/feed/ipk/Packages.gz" "$WORK/feed/ipk/Packages.sig"
python3 "$HERE/ipk-index.py" "$WORK/feed/ipk"
$DOCKER run --rm -v "$WORK/feed/ipk:/feed" -v "$KEYS:/keys:ro" openwrt/rootfs:x86-64-24.10.5 sh -c \
	'usign -S -m /feed/Packages -s /keys/opkg.sec -x /feed/Packages.sig && chown '"$(id -u):$(id -g)"' /feed/Packages.sig'

cp "$KEYS/netcurfew-apk.pem" "$KEYS/netcurfew-opkg.pub" "$WORK/feed/"
# the installer of this tag
curl -fsSL -o "$dl/install.sh" "https://raw.githubusercontent.com/$REPO/$TAG/install.sh"
head -n1 "$dl/install.sh" | grep -q '^#!/bin/sh' && sh -n "$dl/install.sh" || { echo "install.sh of $TAG looks wrong" >&2; exit 1; }
cp "$dl/install.sh" "$WORK/feed/install.sh"
printf '%s\n' "${TAG#v}" > "$WORK/feed/VERSION"
chmod -R a+rX "$WORK/feed"

if [ -n "${FEED_DEST:-}" ]; then
	rsync -rlt --delete --chmod=D755,F644 "$WORK/feed/" "$FEED_DEST/"
	echo "published $TAG to $FEED_DEST"
else
	echo "built in $WORK/feed (set FEED_DEST to upload)"
fi
