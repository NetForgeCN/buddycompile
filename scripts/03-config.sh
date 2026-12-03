#!/bin/sh
# Stage 3: find or create/edit the OpenWrt .config. Run ON THE BUILD MACHINE.
# The user is in full control of package selection; this script never injects
# a hardcoded package list.
#
# Usage:
#   03-config.sh <openwrt-dir> menuconfig     # interactive config editor
#   03-config.sh <openwrt-dir> defconfig      # create a minimal default config
#   03-config.sh <openwrt-dir> from <file>    # import an existing .config
#   03-config.sh <openwrt-dir> show           # show current selection summary
set -eu
OWRT_DIR=${1:?usage: 03-config.sh <openwrt-dir> <action> [file]}
ACTION=${2:?usage: 03-config.sh <openwrt-dir> <action> [file]}
KIT_DIR=$(cd "$(dirname "$0")/.." && pwd)
OWRT_DIR=$(cd "$OWRT_DIR" && pwd)
cd "$OWRT_DIR"

# Decisions a diffconfig export cannot carry (see configs/decisions.config).
# Always the last config step: defconfig is what drops them.
apply_decisions() {
	sh "$KIT_DIR/scripts/config-decisions.sh" "$OWRT_DIR"
}

case "$ACTION" in
	menuconfig)
		# Always normalize against the CURRENT package set before entering
		# menuconfig: prepare.sh may have added/removed packages since the
		# last config write, and stale symbols must not leak into the menu.
		# defconfig keeps everything the user explicitly set and only fills
		# defaults / drops symbols that no longer exist.
		if [ -f .config ]; then
			echo "refreshing .config against the current package set with 'make defconfig'"
		else
			echo "no .config yet; seeding one with 'make defconfig'"
		fi
		make defconfig
		echo "opening menuconfig — select your target and packages, then Save & Exit"
		make menuconfig
		make defconfig
		apply_decisions
		;;
	defconfig)
		echo "creating default .config (x86/64 target is a starting point)"
		make defconfig
		apply_decisions
		;;
	from)
		CFG=${3:?usage: 03-config.sh <openwrt-dir> from <config-file>}
		[ -s "$CFG" ] || { echo "config file missing/empty: $CFG" >&2; exit 1; }
		cp "$CFG" .config
		make defconfig
		apply_decisions
		echo "imported config from $CFG"
		;;
	show)
		[ -f .config ] || { echo "no .config yet" >&2; exit 1; }
		echo "--- target ---"
		grep -E '^CONFIG_TARGET_.*=y$' .config | head -10 || true
		echo "--- selected packages ---"
		grep -E '^CONFIG_PACKAGE_.*=y$' .config | head -60 || true
		;;
	*)
		echo "unknown action: $ACTION" >&2
		exit 2
		;;
esac
