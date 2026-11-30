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
  # HIDDEN is what makes this behave like a luci.mk translation package.
  # With a TITLE (and especially with SUBMENU) the generated Kconfig gets a
  # prompt, so it appears as "LuCI -> 5. Translations ->
  # luci-i18n-daeuniverse-zh-cn" and has to be ticked by hand -- which is
  # exactly what a translation package must not require. scripts/
  # package-metadata.pl clears the title for hidden packages
  # (`$pkg->{hidden} and $title = ""`) and only then emits the promptless
  # `tristate` that all 200+ luci-i18n-* packages use.
  HIDDEN:=1
  TITLE:=Chinese translation for luci-app-daeuniverse (official release)
  DEPENDS:=+luci-app-daeuniverse
  # DEFAULT is mandatory for a hidden package: metadata.pl skips the
  # `m if ALL` fallback for hidden ones (`unless ($pkg->{hidden})`), so without
  # it the package would never be selected by anything. Mirrors luci.mk's
  # LuciTranslation: choosing Chinese in LuCI -> Translations
  # (LUCI_LANG_zh_Hans) pulls this in automatically.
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
