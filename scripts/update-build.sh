#!/bin/sh
# Sync this kit's latest code into an existing OpenWrt tree and rebuild the
# firmware. Package selection is never chosen here; .config is normalized
# against the current package set by the callees, which report every symbol
# they flip (see scripts/lib-config.sh).
#
# Two modes:
#   default  -- for the BUILD MACHINE (pull-only, no git push credentials needed):
#       1. sync.sh: git pull this kit, re-inject packages/vendor into the
#          OpenWrt tree, regenerate menus and reconcile .config
#       2. 04-build.sh: make download + make -jN
#      Upstream refreshes reach the build machine via the daily "Refresh pins"
#      workflow (which pushes to GitHub) and this pull -- the build machine
#      never needs write access to the kit repo.
#
#   --refresh -- for a machine WITH push credentials (the "source of truth"):
#       additionally run every pin script first and, if anything changed,
#       commit + push, so the very same run both discovers upstream updates
#       and propagates them. Use this on your dev machine, not the builder.
#
# Requires an existing .config in the OpenWrt tree -- this script NEVER
# chooses packages for you. A missing .config is a hard error.
#
# Usage:
#   scripts/update-build.sh <openwrt-dir> [jobs]
#   scripts/update-build.sh --refresh <openwrt-dir> [jobs]
set -eu
REFRESH=0
if [ "${1:-}" = "--refresh" ]; then
	REFRESH=1
	shift
fi
OWRT_DIR=${1:?usage: update-build.sh [--refresh] <openwrt-dir> [jobs]}
JOBS=${2:-$(nproc)}
KIT_DIR=$(cd "$(dirname "$0")/.." && pwd)
OWRT_DIR=$(cd "$OWRT_DIR" && pwd)

echo "==> update-build: kit=$KIT_DIR openwrt=$OWRT_DIR jobs=$JOBS refresh=$REFRESH"

[ -f "$OWRT_DIR/.config" ] || {
	echo "update-build: no .config in $OWRT_DIR -- create it first with 03-config.sh" >&2
	exit 1
}

# Interrupt guard only. sync.sh and 04-build.sh reconcile .config against the
# current package set and REPORT every flipped symbol; restoring the pre-run
# copy here would silently undo exactly that (and drop dependency `select`s
# added since the last config write). Only a signal gets the old copy back,
# because a defconfig killed halfway can leave .config truncated.
cfg_backup=$(mktemp)
cp "$OWRT_DIR/.config" "$cfg_backup"
restore_cfg() {
	echo "update-build: interrupted — restoring .config from $cfg_backup" >&2
	cp "$cfg_backup" "$OWRT_DIR/.config" 2>/dev/null || true
	rm -f "$cfg_backup"
	exit 130
}
trap restore_cfg INT HUP TERM

cd "$KIT_DIR"

if [ "$REFRESH" -eq 1 ]; then
	# 1. Refresh all upstreams. Scripts are idempotent: no upstream movement
	#    means no file change, so the commit step below is skipped.
	echo "==> [1/3] refresh upstream pins"
	python3 scripts/pin-sources.py
	python3 scripts/pin-daeuniverse.py
	python3 scripts/pin-geodata.py
	sh scripts/check-vendor.sh

	# 2. Commit + push if the pins actually changed -- but ONLY stage the paths
	#    the pin scripts own. `git add -A` here would sweep unrelated local
	#    edits (configs, README, half-finished work) into an auto-commit.
	PIN_PATHS="pins package/daeuniverse/pins.mk package/net/v2ray-geodata/pins.mk manifest/upstream.lock vendor package"
	if ! git -C "$KIT_DIR" diff --quiet -- $PIN_PATHS || \
	   ! git -C "$KIT_DIR" diff --cached --quiet -- $PIN_PATHS; then
		branch=$(git -C "$KIT_DIR" symbolic-ref --quiet --short HEAD || echo "")
		[ -n "$branch" ] || { echo "update-build: detached HEAD, cannot commit" >&2; exit 1; }
		git -C "$KIT_DIR" add -- $PIN_PATHS
		git -C "$KIT_DIR" commit -m "chore: auto-refresh upstream pins ($(date +%Y%m%d-%H%M))"
		git -C "$KIT_DIR" remote get-url origin >/dev/null 2>&1 && \
			git -C "$KIT_DIR" push origin "$branch"
	else
		echo "==> [2/3] no upstream changes; nothing to commit"
	fi
fi

# 3. Sync the (possibly updated) kit into the OpenWrt tree. sync.sh pulls
#    from GitHub; at this point it is already at the latest commit.
echo "==> [sync] pull kit + inject packages into OpenWrt tree"
sh "$KIT_DIR/scripts/sync.sh" "$OWRT_DIR"

# 4. Download + build.
echo "==> [build] download + make -j$JOBS"
sh "$KIT_DIR/scripts/04-build.sh" "$OWRT_DIR" "$JOBS"

trap - INT HUP TERM
rm -f "$cfg_backup"

echo "==> update-build: done. Images in $OWRT_DIR/bin/targets/x86/64/:"
# Avoid `find -printf`: it is GNU-only and the README promises macOS support
# for the orchestration scripts. `basename` is portable POSIX.
for f in "$OWRT_DIR"/bin/targets/x86/64/*.img "$OWRT_DIR"/bin/targets/x86/64/*.img.gz; do
	[ -f "$f" ] && echo "  $(basename "$f")"
done | sort
