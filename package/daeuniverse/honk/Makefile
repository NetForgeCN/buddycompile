include $(CURDIR)/../repack.mk

PKG_NAME:=honk
PKG_VERSION:=$(DAEU_VERSION_HONK)
PKG_SOURCE:=$(DAEU_ASSET_HONK)
PKG_SOURCE_URL:=$(DAEU_UPSTREAM_BASE)
PKG_HASH:=$(DAEU_HASH_HONK)
PKG_LICENSE:=AGPL-3.0-only
REPACK_PROBE:=usr/bin/honk-core

define Package/honk
  $(call Repack/template,x86_64)
  SECTION:=net
  CATEGORY:=Network
  TITLE:=honk eBPF proxy core (official prebuilt)
  DEPENDS:=@x86_64 +libc +ca-bundle +kmod-sched-core +kmod-sched-bpf \
	+kmod-veth +kmod-nft-queue +v2ray-geoip +v2ray-geosite
endef

include $(INCLUDE_DIR)/package.mk

Build/Prepare = $(call Repack/Prepare)
Build/Configure = $(call Repack/Configure)
Build/Compile = $(call Repack/Compile)

define Package/honk/install
	$(call Repack/install,$(1))
endef

$(eval $(call BuildPackage,honk))
