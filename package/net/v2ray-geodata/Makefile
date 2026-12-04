# Replacement for the official feeds/packages/net/v2ray-geodata.
# Data comes from NetForgeCN/v2ray-rules-dat (Loyalsoldier full rule set plus
# the netforge-* ad tags), pinned by scripts/pin-geodata.py. See NOTICE for the
# upstream lineage and the per-asset licenses.
include $(TOPDIR)/rules.mk
include $(CURDIR)/pins.mk

PKG_NAME:=v2ray-geodata
PKG_RELEASE:=1
PKG_MAINTAINER:=NetForgeCN
# Must match the upstream data source and NetForgeCN/Loyalsoldier's own
# packaging layer: geoip is CC-BY-SA-4.0, geosite is GPL-3.0. It used to say
# MIT here, which understated the obligations on the data we redistribute.
PKG_LICENSE:=CC-BY-SA-4.0 AND GPL-3.0

GEO_BASE:=https://github.com/NetForgeCN/v2ray-rules-dat/releases/download/$(GEO_TAG)/

define Download/geoip
  URL:=$(GEO_BASE)
  URL_FILE:=geoip.dat
  FILE:=geoip.dat.$(GEO_TAG)
  HASH:=$(GEOIP_SHA256)
endef

define Download/geosite
  URL:=$(GEO_BASE)
  URL_FILE:=geosite.dat
  FILE:=geosite.dat.$(GEO_TAG)
  HASH:=$(GEOSITE_SHA256)
endef

define Package/v2ray-geodata/template
  SECTION:=net
  CATEGORY:=Network
  SUBMENU:=IP Addresses and Names
  URL:=https://github.com/NetForgeCN/v2ray-rules-dat
  PKGARCH:=all
endef

define Package/v2ray-geoip
  $(call Package/v2ray-geodata/template)
  TITLE:=GeoIP List for V2Ray (NetForgeCN)
  PROVIDES:=@v2ray-geodata @xray-geodata @xray-geoip
  VERSION:=$(GEO_TAG)-r$(PKG_RELEASE)
  LICENSE:=CC-BY-SA-4.0
endef

define Package/v2ray-geosite
  $(call Package/v2ray-geodata/template)
  TITLE:=Geosite List for V2Ray (NetForgeCN)
  PROVIDES:=@v2ray-geodata @xray-geodata @xray-geosite
  VERSION:=$(GEO_TAG)-r$(PKG_RELEASE)
  LICENSE:=GPL-3.0
endef

# NetForgeCN does not publish iran.dat. Keep the virtual provider so that
# third-party packages depending on @xray-geosite-ir still resolve.
define Package/v2ray-geosite-ir
  $(call Package/v2ray-geodata/template)
  TITLE:=Iran Geosite virtual provider (stub)
  PROVIDES:=@xray-geosite-ir
  VERSION:=1-r$(PKG_RELEASE)
  LICENSE:=GPL-3.0
endef

include $(INCLUDE_DIR)/package.mk

define Build/Prepare
	$(call Download,geoip)
	$(call Download,geosite)
endef

define Build/Compile
endef

define Package/v2ray-geoip/install
	$(INSTALL_DIR) $(1)/usr/share/v2ray $(1)/usr/share/xray
	$(INSTALL_DATA) $(DL_DIR)/geoip.dat.$(GEO_TAG) $(1)/usr/share/v2ray/geoip.dat
	$(LN) ../v2ray/geoip.dat $(1)/usr/share/xray/geoip.dat
endef

define Package/v2ray-geosite/install
	$(INSTALL_DIR) $(1)/usr/share/v2ray $(1)/usr/share/xray
	$(INSTALL_DATA) $(DL_DIR)/geosite.dat.$(GEO_TAG) $(1)/usr/share/v2ray/geosite.dat
	$(LN) ../v2ray/geosite.dat $(1)/usr/share/xray/geosite.dat
endef

define Package/v2ray-geosite-ir/install
	@true
endef

$(eval $(call BuildPackage,v2ray-geoip))
$(eval $(call BuildPackage,v2ray-geosite))
$(eval $(call BuildPackage,v2ray-geosite-ir))
