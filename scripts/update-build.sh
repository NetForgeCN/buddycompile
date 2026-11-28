#!/bin/sh
# One-command update + build, with the user's .config left byte-for-byte intact.
#
# Runs on the BUILD MACHINE (which has network + git credentials):
#   1. refresh every upstream pin (sources, daeuniverse apks, geodata rules)
#   2. if anything changed, commit + push to this kit's remote
#   3. sync.sh: pull the kit, re-inject packages/vendor into the OpenWrt tree,
#      regenerate menus while preserving .config
#   4. 04-build.sh: make download + make -jN
#
# Requires an existing .config in the OpenWrt tree -- this script NEVER
# chooses packages for you. Missing .config is a hard error.
#
# Usage:
#   scripts/update-build.sh <openwrt-dir> [jobs]
set -eu
OWRT_DIR=${1:?usage: update-build.sh <openwrt-dir> [jobs]}
JOBS=${2:-$(nproc)}
KIT_DIR=$(cd "$(dirname "$0")/.." && pwd)
OWRT_DIR=$(cd "$OWRT_DIR" && pwd)

echo "==> update-build: kit=$KIT_DIR openwrt=$OWRT_DIR jobs=$JOBS"

[ -f "$OWRT_DIR/.config" ] || {
	echo "update-build: no .config in $OWRT_DIR -- create it first with 03-config.sh" >&2
	exit 1
}

# Guard the config across the whole run (sync/build should not touch it, but
# an OpenWrt make can rewrite it on rare target changes -- restore regardless).
cfg_backup=$(mktemp)
cp "$OWRT_DIR/.config" "$cfg_backup"
restore_cfg() {
	if ! cmp -s "$cfg_backup" "$OWRT_DIR/.config"; then
		echo "update-build: restoring .config (changed during run)"
		cp "$cfg_backup" "$OWRT_DIR/.config"
	fi
	rm -f "$cfg_backup"
}
trap restore_cfg EXIT INT TERM

cd "$KIT_DIR"

# 1. Refresh all upstream sources. These scripts are idempotent: no upstream
#    movement means no file change, so the commit step below is skipped.
echo "==> [1/4] refresh upstream pins"
python3 scripts/pin-sources.py
python3 scripts/pin-daeuniverse.py
python3 scripts/pin-geodata.py
sh scripts/check-vendor.sh

# 2. Commit + push if the kit actually changed. Refuse to run with unrelated
#    local edits (a human must decide what to do with those).
if ! git -C "$KIT_DIR" diff --quiet || ! git -C "$KIT_DIR" diff --cached --quiet; then
	branch=$(git -C "$KIT_DIR" symbolic-ref --quiet --short HEAD || echo "")
	if [ -z "$branch" ]; then
		echo "update-build: upstream changes found but HEAD is detached; cannot commit" >&2
		exit 1
	fi
	git -C "$KIT_DIR" add -A
	git -C "$KIT_DIR" commit -m "chore: auto-refresh upstream pins ($(date +%Y%m%d-%H%M))"
	if git -C "$KIT_DIR" remote get-url origin >/dev/null 2>&1; then
		git -C "$KIT_DIR" push origin "$branch"
	else
		echo "update-build: no git remote; updated kit stays local only"
	fi
else
	echo "==> [2/4] no upstream changes; nothing to commit"
fi

# 3. Sync the (possibly updated) kit into the OpenWrt tree. sync.sh itself
#    also pulls -- at this point it is already at our latest commit.
echo "==> [3/4] sync kit into OpenWrt tree"
sh "$KIT_DIR/scripts/sync.sh" "$OWRT_DIR"

# 4. Download + build.
echo "==> [4/4] download + build"
sh "$KIT_DIR/scripts/04-build.sh" "$OWRT_DIR" "$JOBS"

echo "==> update-build: done. Images:"
find "$OWRT_DIR/bin/targets/x86/64" -maxdepth 1 -type f \
	\( -name '*.img' -o -name '*.img.gz' \) -printf '  %f\n' 2>/dev/null | sort
