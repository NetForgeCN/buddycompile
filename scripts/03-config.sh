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
# Where the user ran the command. Relative paths (configs/user.config, the tree
# itself) mean "relative to here", never "relative to the OpenWrt tree" -- this
# script cd's into the tree, and `cp configs/user.config .config` used to look
# for configs/ INSIDE openwrt/ and fail.
INVOKE_DIR=$(pwd)
OWRT_DIR=${1:?usage: 03-config.sh <openwrt-dir> <action> [file]}
ACTION=${2:?usage: 03-config.sh <openwrt-dir> <action> [file]}
OWRT_DIR=$(cd "$OWRT_DIR" && pwd)
KIT_DIR=$(cd "$(dirname "$0")/.." && pwd)
# shellcheck source=scripts/lib-config.sh
. "$KIT_DIR/scripts/lib-config.sh"
cd "$OWRT_DIR"

# Same treatment as 04-build.sh: kconfig's package-metadata diagnostics
# (prosody's missing lua*5.4 deps, luci-app-weechat's recursive dependency) are
# upstream and non-fatal, so capture them and print one summary line instead of
# letting "error:" scroll past as if this failed.
run_defconfig() {
	_log="$OWRT_DIR/.buddy-defconfig.log"
	if ! make defconfig >"$_log" 2>&1; then
		echo "defconfig failed — full output:" >&2
		sed 's/^/  | /' "$_log" >&2
		return 1
	fi
	config_report_kconfig_noise "$_log" "config"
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
		run_defconfig
		echo "opening menuconfig — select your target and packages, then Save & Exit"
		make menuconfig
		run_defconfig
		;;
	defconfig)
		echo "creating default .config (x86/64 target is a starting point)"
		run_defconfig
		;;
	from)
		CFG=${3:?usage: 03-config.sh <openwrt-dir> from <config-file>}
		# Resolve against INVOKE_DIR, not the tree we already cd'ed into.
		case "$CFG" in
			/*) ;;
			*) CFG="$INVOKE_DIR/$CFG" ;;
		esac
		[ -s "$CFG" ] || { echo "config file missing/empty: $CFG" >&2; exit 1; }
		cp "$CFG" .config
		run_defconfig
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
