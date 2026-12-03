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
OWRT_DIR=${1:?usage: sync.sh <openwrt-dir> [kit-dir]}
KIT_DIR=${2:-$(cd "$(dirname "$0")/.." && pwd)}
OWRT_DIR=$(cd "$OWRT_DIR" && pwd)
KIT_DIR=$(cd "$KIT_DIR" && pwd)
# shellcheck source=scripts/lib-config.sh
. "$KIT_DIR/scripts/lib-config.sh"

echo "sync: kit=$KIT_DIR openwrt=$OWRT_DIR"

# 1. Pull the latest kit code (skip if not a git checkout or no remote).
#    Do NOT let a bare `git pull` decide the branch: a fresh checkout on the
#    build machine often has no upstream tracking configured, and `git pull`
#    then fails under `set -e` (observed 2026-11-28). Resolve the branch
#    explicitly. Refuse to pull over uncommitted local edits -- those need a
#    human decision, not a silent fast-forward.
if [ -d "$KIT_DIR/.git" ] && git -C "$KIT_DIR" remote get-url origin >/dev/null 2>&1; then
	branch=$(git -C "$KIT_DIR" symbolic-ref --quiet --short HEAD || echo "")
	if [ -z "$branch" ]; then
		echo "sync: detached HEAD, skipping pull" >&2
	elif ! git -C "$KIT_DIR" diff --quiet || ! git -C "$KIT_DIR" diff --cached --quiet; then
		echo "sync: kit has uncommitted changes; refusing to pull -- commit or stash them first" >&2
		exit 1
	else
		echo "sync: git pull --ff-only origin $branch"
		git -C "$KIT_DIR" pull --ff-only origin "$branch"
	fi
else
	echo "sync: kit has no git remote, skipping pull"
fi

# 2. Re-inject packages + vendor binaries into dl/ + purge stale caches.
sh "$KIT_DIR/scripts/prepare.sh" "$OWRT_DIR"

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
			echo "sync: interrupted — restoring .config from $cfg_prev" >&2
			cp "$cfg_prev" .config 2>/dev/null || true
		fi
	}
	trap restore_config HUP INT TERM
	# A failed defconfig leaves .config truncated, and the old code just exited
	# (`set -e`) with that file on disk: the next build then read a broken
	# config. 04-build.sh always restored; this does the same now.
	# Quiet run captured to a log: kconfig's metadata diagnostics (prosody's
	# missing lua*5.4 deps, luci-app-weechat's recursive dependency) are
	# printed regardless of selection and are summed up by the reporter below.
	_cfg_log="$OWRT_DIR/.buddy-defconfig.log"
	if ! make -j1 defconfig >"$_cfg_log" 2>&1; then
		echo "sync: defconfig failed — re-running with V=s to reveal the error" >&2
		make -j1 V=s defconfig || true
		restore_config
		exit 1
	fi
	config_report_kconfig_noise "$_cfg_log" "sync"
	trap - HUP INT TERM
	config_reconcile "$cfg_prev" "sync"
else
	echo "sync: no .config yet — run 03-config.sh menuconfig next"
fi

echo "sync: done. If you changed package menus, re-run 'make menuconfig' to see them."
