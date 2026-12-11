include $(CURDIR)/../repack.mk

# Bumped whenever packaging metadata changes: the payload is byte-identical,
# so without a release bump apk keeps the installed package current and the
# new conffiles never reach the router.
PKG_RELEASE:=2

PKG_NAME:=luci-app-airplay2
PKG_VERSION:=$(AIRPLAY2_VERSION_LUCI)
PKG_SOURCE:=$(AIRPLAY2_ASSET_LUCI)
PKG_SOURCE_URL:=$(AIRPLAY2_UPSTREAM_BASE)
PKG_HASH:=$(AIRPLAY2_HASH_LUCI)
PKG_LICENSE:=GPL-3.0-only
REPACK_PROBE:=usr/share/luci/menu.d/luci-app-airplay2.json

define Package/luci-app-airplay2
  $(call Repack/template,all)
  SECTION:=luci
  CATEGORY:=LuCI
  SUBMENU:=3. Applications
  TITLE:=LuCI for Apple AirPlay 2 receiver (official prebuilt)
  DEPENDS:=@x86_64 +luci-base +alsa-utils +airplay2
endef

include $(INCLUDE_DIR)/package.mk

Build/Prepare = $(call Repack/Prepare)
Build/Configure = $(call Repack/Configure)
Build/Compile = $(call Repack/Compile)

define Package/luci-app-airplay2/conffiles
/etc/config/airplay2
endef

define Package/luci-app-airplay2/install
	$(call Repack/install,$(1))
endef

$(eval $(call BuildPackage,luci-app-airplay2))
