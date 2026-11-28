#!/bin/sh
# Sync this kit's latest code into an existing OpenWrt tree and refresh the
# package menu. This is the single command to run after `git pull` on the
# build machine -- it replaces the manual sequence we used during debugging:
#   git pull; prepare.sh; rm tmp/info; make defconfig
#
# It preserves your .config: any defconfig run here is only to regenerate
# tmp/.config-package.in after package changes, and your .config is backed up
# and restored byte-for-byte.
#
# Usage (ON THE BUILD MACHINE):
#   scripts/sync.sh <openwrt-dir> [kit-dir]
set -eu
OWRT_DIR=${1:?usage: sync.sh <openwrt-dir> [kit-dir]}
KIT_DIR=${2:-$(cd "$(dirname "$0")/.." && pwd)}
OWRT_DIR=$(cd "$OWRT_DIR" && pwd)
KIT_DIR=$(cd "$KIT_DIR" && pwd)

echo "sync: kit=$KIT_DIR openwrt=$OWRT_DIR"

# 1. Pull the latest kit code (skip if not a git checkout or no remote).
if [ -d "$KIT_DIR/.git" ] && git -C "$KIT_DIR" remote get-url origin >/dev/null 2>&1; then
	echo "sync: git pull"
	git -C "$KIT_DIR" pull --ff-only
else
	echo "sync: kit has no git remote, skipping pull"
fi

# 2. Re-inject packages + vendor binaries into dl/ + purge stale caches.
sh "$KIT_DIR/scripts/prepare.sh" "$OWRT_DIR"

# 3. Regenerate the package menu (tmp/.config-package.in) after package
#    changes, while preserving the user's .config exactly.
cd "$OWRT_DIR"
if [ -f .config ]; then
	tmpcfg=$(mktemp)
	cp .config "$tmpcfg"
	make -j1 defconfig >/dev/null
	if ! cmp -s .config "$tmpcfg"; then
		echo "sync: restoring .config (defconfig would have changed it)"
		cp "$tmpcfg" .config
	fi
	rm -f "$tmpcfg"
else
	echo "sync: no .config yet — run 03-config.sh menuconfig next"
fi

echo "sync: done. If you changed package menus, re-run 'make menuconfig' to see them."
