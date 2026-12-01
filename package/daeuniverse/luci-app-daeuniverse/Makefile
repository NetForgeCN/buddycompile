include $(CURDIR)/../repack.mk

# Bumped whenever the packaging metadata changes (conffiles, deps): the payload
# is byte-identical, so without a release bump apk considers the installed
# package current and keeps the old metadata -- and the new conffiles never
# reach the router.
PKG_RELEASE:=2

PKG_NAME:=luci-app-daeuniverse
PKG_VERSION:=$(DAEU_VERSION_LUCI)
PKG_SOURCE:=$(DAEU_ASSET_LUCI)
PKG_SOURCE_URL:=$(DAEU_UPSTREAM_BASE)
PKG_HASH:=$(DAEU_HASH_LUCI)
PKG_LICENSE:=Apache-2.0
REPACK_PROBE:=usr/share/luci/menu.d/luci-app-daeuniverse.json

define Package/luci-app-daeuniverse
  $(call Repack/template,all)
  SECTION:=luci
  CATEGORY:=LuCI
  SUBMENU:=3. Applications
  TITLE:=LuCI support for DAE Universe (official release)
  DEPENDS:=@x86_64 +luci-base +unzip +honk +dae
endef

define Package/luci-app-daeuniverse/conffiles
/etc/config/daeuniverse
/etc/daeuniverse/honk/config.dae
/etc/daeuniverse/honk/config.d/api.dae
/etc/daeuniverse/honk/config.d/dns.dae
/etc/daeuniverse/honk/config.d/node.dae
/etc/daeuniverse/honk/config.d/route.dae
/etc/daeuniverse/dae/config.dae
/etc/daeuniverse/dae/api.dae
/etc/daeuniverse/dae/config.d/global.dae
/etc/daeuniverse/dae/config.d/dns.dae
/etc/daeuniverse/dae/config.d/node.dae
/etc/daeuniverse/dae/config.d/subscription.dae
/etc/daeuniverse/dae/config.d/group.dae
/etc/daeuniverse/dae/config.d/routing.dae
endef

include $(INCLUDE_DIR)/package.mk

# The LuCI payload ships exactly as upstream builds it: nothing is patched
# after apk extract. Both former patches are gone -- upstream fixed the ucode
# `export function` semicolons, and the log path is kept upstream-verbatim.

Build/Prepare = $(call Repack/Prepare)
Build/Configure = $(call Repack/Configure)
Build/Compile = $(call Repack/Compile)

define Package/luci-app-daeuniverse/install
	$(call Repack/install,$(1))
endef

$(eval $(call BuildPackage,luci-app-daeuniverse))
