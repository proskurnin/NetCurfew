#!/bin/sh
# SPDX-License-Identifier: Apache-2.0
# Installs NetCurfew from its signed package feed, so later updates come with
# the package manager. Only NetCurfew's own packages are installed or upgraded:
# their dependencies are added when missing but never upgraded here.
#
#   wget -qO- https://netcurfew.proskurnin.com/install.sh | sh
#   sh install.sh uninstall     remove the package and the feed (settings are kept)
#   sh install.sh source        install the GitHub sources without a package
#                               (development; NETCURFEW_REF, NETCURFEW_TARBALL)
set -e

FEED="${NETCURFEW_FEED:-https://netcurfew.proskurnin.com/feed}"
REPO="${NETCURFEW_REPO:-proskurnin/NetCurfew}"
REF="${NETCURFEW_REF:-main}"
TMP=/tmp/netcurfew-install
PKGS="luci-app-netcurfew luci-i18n-netcurfew-ru"
DEPS="rpcd-mod-ucode ucode ucode-mod-fs ucode-mod-uci ucode-mod-uloop nftables kmod-nft-fib"

say() { echo "netcurfew: $*"; }
die() { say "$*"; exit 1; }
has_apk() { command -v apk >/dev/null 2>&1; }

pkg_installed() {
	if has_apk; then apk info -e luci-app-netcurfew >/dev/null 2>&1
	else opkg status luci-app-netcurfew 2>/dev/null | grep -q '^Status:.*installed'; fi
}

fetch() { uclient-fetch -q -O "$2" "$1" || die "cannot download $1"; }

remove_files() {
	/etc/init.d/netcurfew stop 2>/dev/null || true
	/etc/init.d/netcurfew disable 2>/dev/null || true
	rm -f /etc/init.d/netcurfew /usr/sbin/netcurfew /etc/hotplug.d/dhcp/90-netcurfew \
		/usr/share/rpcd/ucode/luci.netcurfew /usr/share/rpcd/acl.d/luci-app-netcurfew.json \
		/usr/share/luci/menu.d/luci-app-netcurfew.json /usr/lib/lua/luci/i18n/netcurfew.*.lmo \
		/etc/uci-defaults/90-netcurfew
	rm -rf /usr/share/ucode/netcurfew /www/luci-static/resources/view/netcurfew \
		/www/luci-static/resources/netcurfew
}

refresh_luci() {
	rm -f /tmp/luci-indexcache* /tmp/luci-modulecache/* 2>/dev/null || true
	/etc/init.d/rpcd restart
}

remove_feed() {
	rm -f /etc/apk/keys/netcurfew.pem /etc/apk/repositories.d/netcurfew.list
	[ -f /etc/opkg/customfeeds.conf ] && sed -i '/^src\/gz netcurfew /d' /etc/opkg/customfeeds.conf
	for k in /etc/opkg/keys/*; do
		[ -f "$k" ] && grep -q 'NetCurfew package feed' "$k" && rm -f "$k"
	done
	return 0
}

uninstall() {
	if pkg_installed; then
		/etc/init.d/netcurfew stop 2>/dev/null || true
		if has_apk; then apk del $PKGS; else opkg remove $PKGS; fi
	else
		remove_files
	fi
	remove_feed
	rm -rf /tmp/netcurfew
	refresh_luci
	say "removed; settings kept in /etc/config/netcurfew* and /etc/netcurfew (delete them by hand if not needed)"
}

add_feed() {
	mkdir -p "$TMP"
	if has_apk; then
		fetch "$FEED/netcurfew-apk.pem" "$TMP/key.pem"
		grep -q 'BEGIN PUBLIC KEY' "$TMP/key.pem" || die "the feed key looks wrong"
		mkdir -p /etc/apk/keys /etc/apk/repositories.d
		cp "$TMP/key.pem" /etc/apk/keys/netcurfew.pem
		echo "$FEED/apk/packages.adb" > /etc/apk/repositories.d/netcurfew.list
	else
		fetch "$FEED/netcurfew-opkg.pub" "$TMP/key.pub"
		fp="$(usign -F -p "$TMP/key.pub")" || die "the feed key looks wrong"
		mkdir -p /etc/opkg/keys
		cp "$TMP/key.pub" "/etc/opkg/keys/$fp"
		touch /etc/opkg/customfeeds.conf
		sed -i '/^src\/gz netcurfew /d' /etc/opkg/customfeeds.conf
		echo "src/gz netcurfew $FEED/ipk" >> /etc/opkg/customfeeds.conf
	fi
	say "package feed added: $FEED"
}

install_pkg() {
	if ! pkg_installed && [ -f /usr/share/ucode/netcurfew/core.uc ]; then
		say "replacing an installation made without a package (settings are kept)"
		remove_files
	fi
	if has_apk; then
		apk update >/dev/null || die "apk update failed"
		# 'apk add -u' would also upgrade every dependency (ucode, rpcd, luci-base);
		# add what is missing, then upgrade only our own packages.
		apk add $PKGS || die "apk add failed"
		apk upgrade $PKGS || die "apk upgrade failed"
	else
		opkg update >/dev/null || die "opkg update failed"
		opkg install $PKGS || die "opkg install failed"
	fi
	/etc/init.d/netcurfew enable
	/etc/init.d/netcurfew restart
	refresh_luci
}

install_source() {
	pkg_installed && die "luci-app-netcurfew is installed as a package; run 'sh install.sh uninstall' first"
	missing=""
	if has_apk; then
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
		fetch "https://codeload.github.com/$REPO/tar.gz/$REF" "$TMP/src.tgz"
	fi
	tar -xzf "$TMP/src.tgz" -C "$TMP"
	SRC=$(find "$TMP" -mindepth 1 -maxdepth 1 -type d | head -1)
	for f in netcurfew netcurfew_devices; do
		[ -f /etc/config/$f ] && rm -f "$SRC/root/etc/config/$f"
	done
	rm -rf "$SRC/root/etc/uci-defaults"
	cp -a "$SRC/root/." /
	mkdir -p /www && cp -a "$SRC/htdocs/." /www/
	mkdir -p /usr/lib/lua/luci/i18n && cp "$SRC"/dist/i18n/*.lmo /usr/lib/lua/luci/i18n/
	chmod 755 /usr/sbin/netcurfew /etc/init.d/netcurfew /etc/hotplug.d/dhcp/90-netcurfew
	/etc/init.d/netcurfew enable
	/etc/init.d/netcurfew restart
	refresh_luci
}

[ -f /etc/openwrt_release ] || die "this is not OpenWrt"
nft list tables 2>/dev/null | grep -q 'inet fw4' || die "firewall4 (nftables) is required, OpenWrt 23.05 or newer"

case "${1:-install}" in
	uninstall) uninstall; exit 0 ;;
	source) install_source ;;
	install) add_feed; install_pkg ;;
	*) die "usage: install.sh [install|uninstall|source]" ;;
esac
rm -rf "$TMP"

say "installed $(/usr/sbin/netcurfew version). Open LuCI -> Services -> NetCurfew."
[ "${1:-install}" = install ] && say "updates: $(has_apk && echo 'apk update && apk upgrade luci-app-netcurfew luci-i18n-netcurfew-ru' || echo 'opkg update && opkg upgrade luci-app-netcurfew luci-i18n-netcurfew-ru')"
[ "$(uci -q get netcurfew.global.enabled)" = 1 ] || say "filtering is OFF: assign devices to groups, then enable it in Settings."
exit 0
