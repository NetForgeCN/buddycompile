include $(CURDIR)/../repack.mk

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
/etc/daeuniverse/dae/config.dae
endef

include $(INCLUDE_DIR)/package.mk

# Upstream apk ships daeuniverse_api.uc with `export function`, which the
# pinned 25.12 ucode cannot parse (rpcd then fails to register luci.daeuniverse
# and every RPC returns -32000). Apply the compat patch after apk extract.
# Resolve the patch path now: CURDIR is the package dir at parse time, but
# make changes directory while running recipes.
UCODE_PATCH := $(CURDIR)/patches/fix-ucode-export-function.sh
# Small, idempotent security fixes on top of the official apk payload:
# dashboard SSRF guard + ACL narrowing. Log handling (clear_log body and the
# common.js get_log expect declaration) is deliberately left upstream-verbatim;
# see the patch header for why those hunks were retired.
LUCI_PATCH := $(CURDIR)/patches/fix-luci-robustness.sh

define Build/Prepare
	$(call Repack/Prepare)
	sh $(UCODE_PATCH) $(PKG_BUILD_DIR)/root
	sh $(LUCI_PATCH) $(PKG_BUILD_DIR)/root
endef
Build/Configure = $(call Repack/Configure)
Build/Compile = $(call Repack/Compile)

define Package/luci-app-daeuniverse/install
	$(call Repack/install,$(1))
endef

$(eval $(call BuildPackage,luci-app-daeuniverse))
