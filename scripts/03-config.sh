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
OWRT_DIR=${1:?用法: 03-config.sh <openwrt目录> <动作> [文件]}
ACTION=${2:?用法: 03-config.sh <openwrt目录> <动作> [文件]}
OWRT_DIR=$(cd "$OWRT_DIR" && pwd)
KIT_DIR=$(cd "$(dirname "$0")/.." && pwd)
# shellcheck source=scripts/lib-config.sh
. "$KIT_DIR/scripts/lib-config.sh"
# shellcheck source=scripts/lib-report.sh
. "$KIT_DIR/scripts/lib-report.sh"
cd "$OWRT_DIR"

# Same treatment as 04-build.sh: kconfig's package-metadata diagnostics
# (prosody's missing lua*5.4 deps, luci-app-weechat's recursive dependency) are
# upstream, printed on every run, and inert. They go to a log file and not to
# the console; the build output stays readable.
#
# A failed or interrupted defconfig can leave .config half-written. The other
# two call sites (sync.sh, 04-build.sh) restore the pre-defconfig copy; this
# one used to just return 1, leaving a truncated config that the next
# `--stage build` would happily read. Keep the successful path byte-for-byte
# as it was (no extra reconciliation output here), only add the rollback.
run_defconfig() {
	_log="$OWRT_DIR/.buddy-defconfig.log"
	_prev=$(config_snapshot) || _prev=""
	_restore_config() {
		if [ -n "$_prev" ] && [ -f "$_prev" ]; then
			echo "[3/4] defconfig 被中断或失败 —— 正在恢复 .config" >&2
			if [ -s "$_prev" ]; then
				cp "$_prev" .config 2>/dev/null || true
			else
				# There was no .config before this call; do not leave an
				# empty file behind pretending to be one.
				rm -f .config
			fi
		fi
	}
	trap _restore_config HUP INT TERM
	if ! make defconfig >"$_log" 2>&1; then
		echo "[3/4] defconfig 失败，完整输出如下：" >&2
		sed 's/^/  | /' "$_log" >&2
		_restore_config
		trap - HUP INT TERM
		return 1
	fi
	trap - HUP INT TERM
	[ -z "$_prev" ] || rm -f "$_prev"
}

_t0=$(now_epoch)

case "$ACTION" in
	menuconfig)
		# Always normalize against the CURRENT package set before entering
		# menuconfig: prepare.sh may have added/removed packages since the
		# last config write, and stale symbols must not leak into the menu.
		# defconfig keeps everything the user explicitly set and only fills
		# defaults / drops symbols that no longer exist.
		if [ -f .config ]; then
			echo "[3/4] 先按当前包集刷新 .config（make defconfig）"
		else
			echo "[3/4] 还没有 .config，先用 make defconfig 生成一份"
		fi
		_t_def=$(now_epoch)
		run_defconfig
		report_elapsed "defconfig" "$_t_def"
		echo "[3/4] 打开 menuconfig：选 Target=x86/64 与要装的包，然后 Save & Exit"
		make menuconfig
		echo "[3/4] 回到脚本：再按当前包集规范化一次 .config"
		run_defconfig
		echo "[3/4] 完成：.config 已保存到 $OWRT_DIR/.config"
		;;
	defconfig)
		echo "[3/4] 生成默认 .config（x86/64 目标只是起点，包还要自己选）"
		_t_def=$(now_epoch)
		run_defconfig
		report_elapsed "defconfig" "$_t_def"
		echo "[3/4] 完成：$OWRT_DIR/.config"
		;;
	from)
		CFG=${3:?用法: 03-config.sh <openwrt目录> from <配置文件>}
		# Resolve against INVOKE_DIR, not the tree we already cd'ed into.
		case "$CFG" in
			/*) ;;
			*) CFG="$INVOKE_DIR/$CFG" ;;
		esac
		[ -s "$CFG" ] || { echo "[3/4] 配置文件不存在或为空：$CFG" >&2; exit 1; }
		echo "[3/4] 导入配置：$CFG"
		cp "$CFG" .config
		run_defconfig
		echo "[3/4] 已导入：${CFG}（并已按当前包集补齐依赖）"
		;;
	show)
		[ -f .config ] || { echo "[3/4] 还没有 .config" >&2; exit 1; }
		echo "--- 目标 ---"
		grep -E '^CONFIG_TARGET_.*=y$' .config | head -10 || true
		echo "--- 已选中的包 ---"
		grep -E '^CONFIG_PACKAGE_.*=y$' .config | head -60 || true
		;;
	*)
		echo "[3/4] 未知动作：$ACTION" >&2
		exit 2
		;;
esac

report_elapsed "第 3 步（配置）" "$_t0"
