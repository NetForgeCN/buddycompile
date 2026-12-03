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
#       2. 04-build.sh --synced: make download + make -jN. The flag tells
#          stage 4 that step 1 already injected the packages and normalised
#          .config, so it skips both instead of redoing them.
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
OWRT_DIR=${1:?用法: update-build.sh [--refresh] <openwrt目录> [并行数]}
JOBS=${2:-$(nproc)}
KIT_DIR=$(cd "$(dirname "$0")/.." && pwd)
OWRT_DIR=$(cd "$OWRT_DIR" && pwd)
# shellcheck source=scripts/lib-report.sh
. "$KIT_DIR/scripts/lib-report.sh"

_all_t0=$(now_epoch)

echo "== 一键同步 + 编译 =="
echo "   本库：$KIT_DIR"
echo "   源码树：${OWRT_DIR}（并行数 ${JOBS}，刷新上游=${REFRESH}）"
echo "   开始时间：$(date '+%Y-%m-%d %H:%M:%S')"

[ -f "$OWRT_DIR/.config" ] || {
	echo "update-build: 源码树里没有 .config —— 请先用 03-config.sh 生成" >&2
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
	echo "update-build: 被中断 —— 正在从 $cfg_backup 恢复 .config" >&2
	cp "$cfg_backup" "$OWRT_DIR/.config" 2>/dev/null || true
	rm -f "$cfg_backup"
	exit 130
}
trap restore_cfg INT HUP TERM

cd "$KIT_DIR"

if [ "$REFRESH" -eq 1 ]; then
	# 1. Refresh all upstreams. Scripts are idempotent: no upstream movement
	#    means no file change, so the commit step below is skipped.
	echo "==> [1/3] 刷新上游 pin（拉取最新 release/源码快照）"
	_t0=$(now_epoch)
	python3 scripts/pin-sources.py
	python3 scripts/pin-daeuniverse.py
	python3 scripts/pin-geodata.py
	sh scripts/check-vendor.sh
	report_elapsed "刷新上游 pin" "$_t0"

	# 2. Commit + push if the pins actually changed -- but ONLY stage the paths
	#    the pin scripts own. `git add -A` here would sweep unrelated local
	#    edits (configs, README, half-finished work) into an auto-commit.
	PIN_PATHS="pins package/daeuniverse/pins.mk package/net/v2ray-geodata/pins.mk manifest/upstream.lock vendor package"
	if ! git -C "$KIT_DIR" diff --quiet -- $PIN_PATHS || \
	   ! git -C "$KIT_DIR" diff --cached --quiet -- $PIN_PATHS; then
		branch=$(git -C "$KIT_DIR" symbolic-ref --quiet --short HEAD || echo "")
		[ -n "$branch" ] || { echo "update-build: 游离 HEAD，无法提交" >&2; exit 1; }
		git -C "$KIT_DIR" add -- $PIN_PATHS
		git -C "$KIT_DIR" commit -m "chore: auto-refresh upstream pins ($(date +%Y%m%d-%H%M))"
		git -C "$KIT_DIR" remote get-url origin >/dev/null 2>&1 && \
			git -C "$KIT_DIR" push origin "$branch"
	else
		echo "==> [2/3] 上游没有变化，无需提交"
	fi
fi

# 3. Sync the (possibly updated) kit into the OpenWrt tree. sync.sh pulls
#    from GitHub; at this point it is already at the latest commit.
echo "==> [同步] 拉取本库最新代码 + 注入包到源码树"
sh "$KIT_DIR/scripts/sync.sh" "$OWRT_DIR"

# 4. Download + build. --synced: sync.sh has just injected the packages and
#    normalised .config, so stage 4 must not repeat either (prepare.sh purges
#    tmp/info, which would make the second defconfig a full kconfig re-parse).
echo "==> [编译] 下载源码 + make -j$JOBS"
sh "$KIT_DIR/scripts/04-build.sh" "$OWRT_DIR" "$JOBS" --synced

trap - INT HUP TERM
rm -f "$cfg_backup"

report_elapsed "同步 + 编译全程" "$_all_t0"
echo "== 全部完成。固件目录（相对本库）：$(path_rel "$KIT_DIR" "$OWRT_DIR/bin/targets/x86/64")"
