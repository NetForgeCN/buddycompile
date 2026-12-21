# Shared logic for repacking the prebuilt airplay2 25.12.6 x86_64 apk artifacts.
# Upstream declares these 25.12.6-built apks valid for the whole 25.12.x
# branch; no 25.12.7-specific asset has been published as of 2026-12-21.
# No upstream source is compiled: apk-tools (built by OpenWrt for the host)
# only reads the ADB container and copies its payload into the firmware.
# The payload is byte-identical to what the upstream SDK produced.
include $(TOPDIR)/rules.mk
include $(CURDIR)/../pins.mk

PKG_RELEASE:=1
HOST_APK:=$(STAGING_DIR_HOST)/bin/apk
PKG_BUILD_DEPENDS:=apk/host

# SECTION/CATEGORY/SUBMENU are declared by each package: LuCI frontends must
# live under LuCI, while the audio cores belong to Sound/Network.
define Repack/template
  PKGARCH:=$(1)
endef

# Reusable prepare macro. It must be assigned to Build/Prepare by each package
# AFTER including package.mk, because package.mk unconditionally resets
# Build/Prepare to Build/Prepare/Default (which cannot unpack .apk containers).
define Repack/Prepare
	rm -rf $(PKG_BUILD_DIR)
	mkdir -p $(PKG_BUILD_DIR)/root
	$(HOST_APK) extract --allow-untrusted --destination $(PKG_BUILD_DIR)/root $(DL_DIR)/$(PKG_SOURCE)
	@test -e "$(PKG_BUILD_DIR)/root/$(REPACK_PROBE)" || { \
		echo "repack: $(PKG_SOURCE) did not contain $(REPACK_PROBE)" >&2; exit 1; \
	}
endef

define Repack/Configure
endef

define Repack/Compile
endef

define Repack/install
	$(CP) $(PKG_BUILD_DIR)/root/. $(1)/
endef
