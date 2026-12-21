include $(CURDIR)/../repack.mk

PKG_NAME:=airplay2
PKG_VERSION:=$(AIRPLAY2_VERSION_AIRPLAY2)
PKG_SOURCE:=$(AIRPLAY2_ASSET_AIRPLAY2)
PKG_SOURCE_URL:=$(AIRPLAY2_UPSTREAM_BASE)
PKG_HASH:=$(AIRPLAY2_HASH_AIRPLAY2)
PKG_LICENSE:=GPL-3.0-only
REPACK_PROBE:=usr/bin/airplay2

define Package/airplay2
  $(call Repack/template,x86_64)
  SECTION:=sound
  CATEGORY:=Sound
  TITLE:=AirPlay and AirPlay 2 compatible audio player (official prebuilt)
  DEPENDS:=@x86_64 @AUDIO_SUPPORT +libpthread +alsa-lib +libconfig +libdaemon \
	+libpopt +libmosquitto +libopenssl +libavahi-client +libsoxr \
	+libplist +libsodium +libgcrypt +libffmpeg-full +libuuid +nqptp
  URL:=https://github.com/mikebrady/shairport-sync
endef

define Package/airplay2/description
  Shairport Sync from the prebuilt 25.12.6 apk (upstream targets 25.12.x; no
  25.12.7-specific asset published). Needs kmod-sound-core (and
  kmod-usb-audio for USB sound cards) selected in the kernel config.
endef

include $(INCLUDE_DIR)/package.mk

Build/Prepare = $(call Repack/Prepare)
Build/Configure = $(call Repack/Configure)
Build/Compile = $(call Repack/Compile)

define Package/airplay2/conffiles
/etc/config/airplay2
endef

define Package/airplay2/install
	$(call Repack/install,$(1))
endef

$(eval $(call BuildPackage,airplay2))
