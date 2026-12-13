#!/bin/sh
# SPDX-License-Identifier: Apache-2.0
# Installs luci-app-netcurfew straight from GitHub (no SDK needed).
#   wget -qO- https://raw.githubusercontent.com/proskurnin/NetCurfew/main/install.sh | sh
#   sh install.sh uninstall
# Offline: NETCURFEW_TARBALL=/tmp/luci-app-netcurfew.tar.gz sh install.sh
set -e

REPO="${NETCURFEW_REPO:-proskurnin/NetCurfew}"
REF="${NETCURFEW_REF:-main}"
TMP=/tmp/netcurfew-install
DEPS="rpcd-mod-ucode ucode ucode-mod-fs ucode-mod-uci ucode-mod-uloop nftables kmod-nft-fib"

say() { echo "netcurfew: $*"; }

uninstall() {
	/etc/init.d/netcurfew stop 2>/dev/null || true
	/etc/init.d/netcurfew disable 2>/dev/null || true
	rm -f /etc/init.d/netcurfew /usr/sbin/netcurfew /etc/hotplug.d/dhcp/90-netcurfew \
		/usr/share/rpcd/ucode/luci.netcurfew /usr/share/rpcd/acl.d/luci-app-netcurfew.json \
		/usr/share/luci/menu.d/luci-app-netcurfew.json /usr/lib/lua/luci/i18n/netcurfew.*.lmo
	rm -rf /usr/share/ucode/netcurfew /www/luci-static/resources/view/netcurfew /tmp/netcurfew
	say "removed; settings kept in /etc/config/netcurfew* and /etc/netcurfew (delete them by hand if not needed)"
	/etc/init.d/rpcd restart
	rm -f /tmp/luci-indexcache* /tmp/luci-modulecache/* 2>/dev/null || true
}

pkg_installed() {
	if command -v apk >/dev/null 2>&1; then apk info -e luci-app-netcurfew >/dev/null 2>&1
	else opkg status luci-app-netcurfew 2>/dev/null | grep -q '^Status:.*installed'; fi
}
if pkg_installed; then
	say "luci-app-netcurfew is installed as a package: update or remove it with apk/opkg"
	say "(packages: https://github.com/$REPO/releases/latest)"
	exit 1
fi

[ "$1" = "uninstall" ] && { uninstall; exit 0; }

[ -f /etc/openwrt_release ] || { say "this is not OpenWrt"; exit 1; }
nft list tables 2>/dev/null | grep -q 'inet fw4' || { say "firewall4 (nftables) is required, OpenWrt 23.05 or newer"; exit 1; }

missing=""
if command -v apk >/dev/null 2>&1; then
	for p in $DEPS; do apk info -e "$p" >/dev/null 2>&1 || missing="$missing $p"; done
	[ -n "$missing" ] && { say "installing:$missing"; apk update >/dev/null; apk add $missing; }
else
	for p in $DEPS; do opkg status "$p" 2>/dev/null | grep -q '^Status:.*installed' || missing="$missing $p"; done
	[ -n "$missing" ] && { say "installing:$missing"; opkg update >/dev/null; opkg install $missing; }
fi

rm -rf "$TMP" && mkdir -p "$TMP"
if [ -n "$NETCURFEW_TARBALL" ]; then
	cp "$NETCURFEW_TARBALL" "$TMP/src.tgz"
else
	say "downloading $REPO@$REF"
	uclient-fetch -q -O "$TMP/src.tgz" "https://codeload.github.com/$REPO/tar.gz/$REF"
fi
tar -xzf "$TMP/src.tgz" -C "$TMP"
SRC=$(find "$TMP" -mindepth 1 -maxdepth 1 -type d | head -1)

for f in netcurfew netcurfew_devices; do
	[ -f /etc/config/$f ] && rm -f "$SRC/root/etc/config/$f"
done
cp -a "$SRC/root/." /
mkdir -p /www && cp -a "$SRC/htdocs/." /www/
mkdir -p /usr/lib/lua/luci/i18n && cp "$SRC"/dist/i18n/*.lmo /usr/lib/lua/luci/i18n/
chmod 755 /usr/sbin/netcurfew /etc/init.d/netcurfew /etc/hotplug.d/dhcp/90-netcurfew
rm -rf "$TMP"

/etc/init.d/netcurfew enable
/etc/init.d/netcurfew restart
/etc/init.d/rpcd restart
rm -f /tmp/luci-indexcache* /tmp/luci-modulecache/* 2>/dev/null || true
say "installed. Open LuCI -> Services -> NetCurfew."
[ "$(uci -q get netcurfew.global.enabled)" = 1 ] || say "filtering is OFF: assign devices to groups, then enable it in Settings."
