include $(CURDIR)/../repack.mk

PKG_NAME:=luci-i18n-daeuniverse-zh-cn
PKG_VERSION:=$(DAEU_VERSION_I18N)
PKG_SOURCE:=$(DAEU_ASSET_I18N)
PKG_SOURCE_URL:=$(DAEU_UPSTREAM_BASE)
PKG_HASH:=$(DAEU_HASH_I18N)
PKG_LICENSE:=Apache-2.0
REPACK_PROBE:=usr/lib/lua/luci/i18n/daeuniverse.zh-cn.lmo

define Package/luci-i18n-daeuniverse-zh-cn
  $(call Repack/template,all)
  SECTION:=luci
  CATEGORY:=LuCI
  SUBMENU:=5. Translations
  TITLE:=Chinese translation for luci-app-daeuniverse (official release)
  DEPENDS:=+luci-app-daeuniverse
  # Match luci.mk's LuciTranslation: selecting Chinese in
  # LuCI -> Translations (LUCI_LANG_zh_Hans) pulls this in automatically,
  # instead of requiring a separate manual tick.
  DEFAULT:=LUCI_LANG_zh_Hans||(ALL&&m)
endef

include $(INCLUDE_DIR)/package.mk

Build/Prepare = $(call Repack/Prepare)
Build/Configure = $(call Repack/Configure)
Build/Compile = $(call Repack/Compile)

define Package/luci-i18n-daeuniverse-zh-cn/install
	$(call Repack/install,$(1))
endef

$(eval $(call BuildPackage,luci-i18n-daeuniverse-zh-cn))
