# Shared logic for repacking the official QiuSimons apk artifacts.
# No upstream source is compiled: apk-tools (built by OpenWrt for the host)
# only reads the ADB container and copies its payload into the firmware.
include $(TOPDIR)/rules.mk
include $(CURDIR)/../pins.mk

PKG_RELEASE:=1
HOST_APK:=$(STAGING_DIR_HOST)/bin/apk

# SECTION/CATEGORY/SUBMENU are declared by each package: LuCI frontends must
# live under LuCI, while the prebuilt cores belong to Network.
define Repack/template
  PKGARCH:=$(1)
  PKG_BUILD_DEPENDS:=apk/host
endef

define Build/Prepare
	rm -rf $(PKG_BUILD_DIR)
	mkdir -p $(PKG_BUILD_DIR)/root
	$(HOST_APK) extract --root $(PKG_BUILD_DIR)/root $(DL_DIR)/$(PKG_SOURCE)
	@test -e "$(PKG_BUILD_DIR)/root/$(REPACK_PROBE)" || { \
		echo "repack: $(PKG_SOURCE) did not contain $(REPACK_PROBE)" >&2; exit 1; \
	}
endef

define Build/Configure
endef

define Build/Compile
endef

define Repack/install
	$(CP) $(PKG_BUILD_DIR)/root/. $(1)/
endef
