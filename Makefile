# SPDX-License-Identifier: Apache-2.0
#
# Build inside an OpenWrt buildroot/SDK with the LuCI feed installed:
#   git clone https://github.com/proskurnin/NetCurfew package/luci-app-netcurfew
#   make package/luci-app-netcurfew/compile
# luci.mk also produces luci-i18n-netcurfew-ru from po/ru/netcurfew.po.

include $(TOPDIR)/rules.mk

LUCI_TITLE:=NetCurfew - per-device internet schedules
LUCI_DESCRIPTION:=Groups devices on the LAN and cuts their internet access on schedules \
  (bedtime, homework hours, presence of another device). Works before transparent \
  proxies (tproxy), handles MAC-translating Wi-Fi repeaters, ships a LuCI UI.
LUCI_DEPENDS:=+luci-base +rpcd-mod-ucode +ucode +ucode-mod-fs +ucode-mod-uci +ucode-mod-uloop \
  +firewall4 +nftables +kmod-nft-fib
LUCI_PKGARCH:=all

PKG_VERSION:=1.4.1
PKG_RELEASE:=1
PKG_LICENSE:=Apache-2.0
PKG_MAINTAINER:=NetCurfew <https://github.com/proskurnin/NetCurfew/issues>
LUCI_URL:=https://netcurfew.proskurnin.com
# Translation packages get the same version as the app (luci.mk would use a date).
PKG_PO_VERSION:=$(PKG_VERSION)-r$(PKG_RELEASE)

define Package/luci-app-netcurfew/conffiles
/etc/config/netcurfew
/etc/config/netcurfew_devices
/etc/netcurfew/
endef

include $(TOPDIR)/feeds/luci/luci.mk

# call BuildPackage - OpenWrt buildroot signature
