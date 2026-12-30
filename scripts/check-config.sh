#!/bin/sh
# Decide whether a config file is usable for a firmware build.
#
# Usage: check-config.sh [config-file]        (default: configs/user.config)
#
# Prints exactly one line on stdout, for CI to append to $GITHUB_OUTPUT:
#   has_config=true      build it
#   has_config=false     nothing to build (missing or empty file)
# Human-readable detail goes to stderr. Exit 1 means the file exists but is
# not a config this workflow can build.
#
# This gate validates the file as a whole (non-empty, not the example, x86/64
# target) and never asserts individual package symbols: configs/user.config is
# a `scripts/diffconfig.sh` export containing only values that differ from
# defaults. Individual symbols are verified where defaults are known: the
# kernel fragments in scripts/kernel-config.sh and the applied
# `openwrt/.config` after `make defconfig`.
set -eu

cfg=${1:-configs/user.config}

if [ ! -s "$cfg" ]; then
	echo "has_config=false"
	echo "no usable config at $cfg - firmware build skipped" >&2
	exit 0
fi

# The example is a reference file, not a config: it is hand-written prose plus
# a few lines. Building it would produce an image nobody asked for.
if grep -q 'Reference only' "$cfg"; then
	echo "error: $cfg is the reference example, not a real config" >&2
	echo "error: export yours with scripts/diffconfig.sh from the OpenWrt tree" >&2
	exit 1
fi

# Without the target this workflow cannot produce an x86_64 image. A
# diffconfig export always writes it (the target is an explicit choice, never
# a default), so this cannot be dropped by a re-export.
if ! grep -qx 'CONFIG_TARGET_x86_64=y' "$cfg"; then
	echo "error: $cfg has no CONFIG_TARGET_x86_64=y" >&2
	echo "error: this workflow only builds x86/64" >&2
	exit 1
fi

echo "has_config=true"
echo "$cfg: $(wc -l <"$cfg" | tr -d ' ') lines, target x86/64" >&2
# Informational only, never a failure: which of this kit's own packages the
# config carries. Missing ones mean a build that is valid but not "buddy".
for pkg in luci-app-oxidns luci-app-lucky luci-app-hevsocks5 luci-app-open_nexttrace luci-app-daeuniverse; do
	if grep -qx "CONFIG_PACKAGE_$pkg=y" "$cfg"; then
		echo "  + $pkg" >&2
	fi
done
