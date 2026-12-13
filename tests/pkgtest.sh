#!/bin/sh
# SPDX-License-Identifier: Apache-2.0
# Package install test, run by the release workflow inside an OpenWrt rootfs
# container: installs the built packages from /pkgs with the package manager
# (dependencies come from the official feeds) and checks the result.
#   docker run --rm -v "$PWD/out:/pkgs:ro" -v "$PWD/tests:/tests:ro" openwrt/rootfs:x86-64-25.12.5 sh /tests/pkgtest.sh
set -e
fail=0
mkdir -p /var/lock /var/run /tmp/run
if command -v apk >/dev/null; then
	apk update >/dev/null 2>&1 || true
	apk add --allow-untrusted /pkgs/luci-app-netcurfew-*.apk /pkgs/luci-i18n-netcurfew-ru-*.apk 2>&1 | tail -5
	apk info -v | grep netcurfew
	echo "deps: $(apk info -R luci-app-netcurfew 2>/dev/null | tr '\n' ' ')"
else
	opkg update >/dev/null 2>&1 || true
	opkg install /pkgs/luci-app-netcurfew_*.ipk /pkgs/luci-i18n-netcurfew-ru_*.ipk 2>&1 | tail -5
	opkg list-installed | grep netcurfew
	echo "deps: $(opkg info luci-app-netcurfew | grep -i depends)"
fi
for f in /usr/sbin/netcurfew /etc/init.d/netcurfew /usr/share/ucode/netcurfew/core.uc /usr/share/rpcd/ucode/luci.netcurfew \
	/www/luci-static/resources/view/netcurfew/overview.js /www/luci-static/resources/netcurfew/releases.json /etc/config/netcurfew \
	/usr/lib/lua/luci/i18n/netcurfew.ru.lmo /usr/share/luci/menu.d/luci-app-netcurfew.json; do
	[ -e "$f" ] && echo "ok  $f" || { echo "MISSING $f"; fail=1; }
done
ls /etc/rc.d | grep -i netcurfew || echo "init not enabled"
echo "version: $(/usr/sbin/netcurfew version)"
[ "$(/usr/sbin/netcurfew version)" = "$(ls /pkgs | sed -n 's/^luci-app-netcurfew[-_]\([0-9.]*\)[-_].*/\1/p' | head -1)" ] || { echo "version mismatch"; fail=1; }
exit $fail
