#!/bin/sh
# Sync this kit's latest code into an existing OpenWrt tree and refresh the
# package menu. This is the single command to run after `git pull` on the
# build machine -- it replaces the manual sequence we used during debugging:
#   git pull; prepare.sh; rm tmp/info; make defconfig
#
# It normalizes your .config against the current package set: the defconfig
# result is kept, because that is what carries `select`s generated from new
# `DEPENDS:=+foo` lines into the image, and every flipped symbol is printed.
# Only an interrupted defconfig restores the previous .config.
#
# Usage (ON THE BUILD MACHINE):
#   scripts/sync.sh <openwrt-dir> [kit-dir]
set -eu
OWRT_DIR=${1:?用法: sync.sh <openwrt目录> [本库目录]}
KIT_DIR=${2:-$(cd "$(dirname "$0")/.." && pwd)}
OWRT_DIR=$(cd "$OWRT_DIR" && pwd)
KIT_DIR=$(cd "$KIT_DIR" && pwd)
# shellcheck source=scripts/lib-config.sh
. "$KIT_DIR/scripts/lib-config.sh"
# shellcheck source=scripts/lib-report.sh
. "$KIT_DIR/scripts/lib-report.sh"

_all_t0=$(now_epoch)
echo "sync: 同步本库到源码树（本库=$KIT_DIR 源码树=${OWRT_DIR}）"

# 0. Cross-version guard. `git pull` updates THIS kit only; it never moves an
#    existing OpenWrt tree to a new tag. Without this check a 25.12.6 tree
#    would be silently rebuilt with 25.12.7 pins/vendor, producing an image
#    whose version still comes from the old tree. Fail with the upgrade steps
#    instead. Only applies when both sides exist (unit tests use fake kits).
if [ -d "$OWRT_DIR/.git" ] && [ -f "$KIT_DIR/pins/openwrt.mk" ]; then
	_want=$(sed -n 's/^OPENWRT_COMMIT:=//p' "$KIT_DIR/pins/openwrt.mk" | tail -n 1)
	_have=$(git -C "$OWRT_DIR" rev-parse HEAD 2>/dev/null || echo "")
	if [ -n "$_want" ] && [ "$_have" != "$_want" ]; then
		cat >&2 <<EOF
sync: 源码树 HEAD=${_have:-未知} 与本库 pin=${_want} 不一致
sync: git pull 只更新本库，不会切换已有 OpenWrt 源码树。跨版本升级请按 README
      「升级编译设备上的 OpenWrt 版本」：备份 .config → 移走旧树 → --stage sources
      → --stage config from <备份> → 编译；不要直接 --update。
EOF
		exit 1
	fi
	echo "sync: 源码树版本与 pin 一致（${_want}）"
fi

# 1. Pull the latest kit code (skip if not a git checkout or no remote).
#    Do NOT let a bare `git pull` decide the branch: a fresh checkout on the
#    build machine often has no upstream tracking configured, and `git pull`
#    then fails under `set -e` (observed 2026-11-28). Resolve the branch
#    explicitly. Refuse to pull over uncommitted local edits -- those need a
#    human decision, not a silent fast-forward.
if [ -d "$KIT_DIR/.git" ] && git -C "$KIT_DIR" remote get-url origin >/dev/null 2>&1; then
	branch=$(git -C "$KIT_DIR" symbolic-ref --quiet --short HEAD || echo "")
	if [ -z "$branch" ]; then
		echo "sync: 当前是游离 HEAD，跳过 git pull" >&2
	elif ! git -C "$KIT_DIR" diff --quiet || ! git -C "$KIT_DIR" diff --cached --quiet; then
		echo "sync: 本库有未提交的改动，拒绝 pull —— 请先 commit 或 stash" >&2
		exit 1
	else
		echo "sync: 拉取本库最新代码（git pull --ff-only origin ${branch}）"
		_t0=$(now_epoch)
		git -C "$KIT_DIR" pull --ff-only origin "$branch"
		report_elapsed "git pull" "$_t0"
	fi
else
	echo "sync: 本库没有 git remote，跳过 pull"
fi

# 2. Re-inject packages + vendor binaries into dl/ + purge stale caches.
echo "sync: 重新注入包、灌 vendor/、清理包缓存"
_t0=$(now_epoch)
sh "$KIT_DIR/scripts/prepare.sh" "$OWRT_DIR"
report_elapsed "注入包与 vendor" "$_t0"

# 3. Regenerate the package menu (tmp/.config-package.in) after package
#    changes. The defconfig result is kept so that dependency `select`s reach
#    .config; lib-config.sh reports every symbol that flipped.
cd "$OWRT_DIR"
if [ -f .config ]; then
	cfg_prev=$(config_snapshot)
	# Restore on a signal mid-defconfig: a half-written .config is worse than
	# a stale one.
	restore_config() {
		if [ -n "$cfg_prev" ] && [ -f "$cfg_prev" ]; then
			echo "sync: 被中断 —— 正在从 $cfg_prev 恢复 .config" >&2
			cp "$cfg_prev" .config 2>/dev/null || true
		fi
	}
	trap restore_config HUP INT TERM
	# A failed defconfig leaves .config truncated, and the old code just exited
	# (`set -e`) with that file on disk: the next build then read a broken
	# config. 04-build.sh always restored; this does the same now.
	# Both streams go to a log: kconfig's upstream metadata diagnostics are
	# inert and would only look like a failure on the console.
	echo "sync: 按当前包集规范化 .config（make defconfig）"
	_cfg_log="$OWRT_DIR/.buddy-defconfig.log"
	_t0=$(now_epoch)
	if ! make -j1 defconfig >"$_cfg_log" 2>&1; then
		echo "sync: defconfig 失败，改用 V=s 重跑以显示真实错误" >&2
		make -j1 V=s defconfig || true
		restore_config
		exit 1
	fi
	report_elapsed "defconfig" "$_t0"
	trap - HUP INT TERM
	config_reconcile "$cfg_prev" "sync"
else
	echo "sync: 还没有 .config —— 下一步跑 03-config.sh menuconfig 选包"
fi

report_elapsed "同步总计" "$_all_t0"
echo "sync: 完成。包有增减的话，重新 'make menuconfig' 才能看到新菜单。"
