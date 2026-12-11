include $(CURDIR)/../repack.mk

PKG_NAME:=nqptp
PKG_VERSION:=$(AIRPLAY2_VERSION_NQPTP)
PKG_SOURCE:=$(AIRPLAY2_ASSET_NQPTP)
PKG_SOURCE_URL:=$(AIRPLAY2_UPSTREAM_BASE)
PKG_HASH:=$(AIRPLAY2_HASH_NQPTP)
PKG_LICENSE:=BSD-3-Clause
REPACK_PROBE:=usr/bin/nqptp

define Package/nqptp
  $(call Repack/template,x86_64)
  SECTION:=net
  CATEGORY:=Network
  TITLE:=Not Quite PTP timing helper for AirPlay 2 (official prebuilt)
  DEPENDS:=@x86_64 +libpthread
  PROVIDES:=nqptp
  URL:=https://github.com/mikebrady/nqptp
endef

define Package/nqptp/description
  NQPTP 1.2.9 (smi11), required by shairport-sync 5.8.2 for AirPlay 2 timing.
  The stock OpenWrt nqptp is 1.2.4 (smi10) and is not compatible.
endef

include $(INCLUDE_DIR)/package.mk

Build/Prepare = $(call Repack/Prepare)
Build/Configure = $(call Repack/Configure)
Build/Compile = $(call Repack/Compile)

define Package/nqptp/install
	$(call Repack/install,$(1))
endef

$(eval $(call BuildPackage,nqptp))
