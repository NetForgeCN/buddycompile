include $(CURDIR)/../repack.mk

PKG_NAME:=luci-i18n-airplay2-zh-cn
PKG_VERSION:=$(AIRPLAY2_VERSION_I18N)
PKG_SOURCE:=$(AIRPLAY2_ASSET_I18N)
PKG_SOURCE_URL:=$(AIRPLAY2_UPSTREAM_BASE)
PKG_HASH:=$(AIRPLAY2_HASH_I18N)
PKG_LICENSE:=GPL-3.0-only
REPACK_PROBE:=usr/lib/lua/luci/i18n/airplay2.zh-cn.lmo

define Package/luci-i18n-airplay2-zh-cn
  $(call Repack/template,all)
  SECTION:=luci
  CATEGORY:=LuCI
  # HIDDEN + DEFAULT make this behave like a luci.mk translation package: no
  # manual tick, selected by the Chinese LuCI language. Mirrors daeuniverse.
  HIDDEN:=1
  TITLE:=Chinese translation for luci-app-airplay2 (official release)
  DEPENDS:=+luci-app-airplay2
  DEFAULT:=LUCI_LANG_zh_Hans||(ALL&&m)
endef

include $(INCLUDE_DIR)/package.mk

Build/Prepare = $(call Repack/Prepare)
Build/Configure = $(call Repack/Configure)
Build/Compile = $(call Repack/Compile)

define Package/luci-i18n-airplay2-zh-cn/install
	$(call Repack/install,$(1))
endef

$(eval $(call BuildPackage,luci-i18n-airplay2-zh-cn))
