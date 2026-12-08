#!/bin/sh
# Stage 4: download sources and build the firmware. Run ON THE BUILD MACHINE.
# Requires a .config produced by 03-config.sh.
#
# Two entry points, and they need different amounts of work:
#   --stage build / --build   nothing has prepared the tree yet, so this script
#                             injects the packages and normalises .config.
#   --update (via sync.sh)    sync.sh did exactly that one minute ago, so it
#                             passes --synced and this script skips both.
# Without the hand-off the update path ran prepare+defconfig twice per build:
# the log showed two "按当前包集规范化 .config" steps, and the second one had
# just wiped the package cache the first had populated, so it paid a full
# kconfig parse (~30 s) to arrive at a byte-identical .config.
set -eu
OWRT_DIR=${1:-}
if [ -z "$OWRT_DIR" ]; then
	echo "用法：sh scripts/04-build.sh <openwrt目录> [并行数] [--synced]" >&2
	exit 2
fi
JOBS=${2:-$(nproc)}
SYNCED=0
case "${3:-}" in
	'') ;;
	--synced) SYNCED=1 ;;
	*)
		echo "未知参数：$3（只支持 --synced）" >&2
		exit 2
		;;
esac
OWRT_DIR=$(cd "$OWRT_DIR" && pwd)
KIT_DIR=$(cd "$(dirname "$0")/.." && pwd)
# shellcheck source=scripts/lib-host.sh
. "$KIT_DIR/scripts/lib-host.sh"
# shellcheck source=scripts/lib-config.sh
. "$KIT_DIR/scripts/lib-config.sh"
# shellcheck source=scripts/lib-report.sh
. "$KIT_DIR/scripts/lib-report.sh"
cd "$OWRT_DIR"

_all_t0=$(now_epoch)

[ -f .config ] || { echo "没有 .config —— 请先跑 03-config.sh 生成配置" >&2; exit 1; }

echo "[4/4] 并行数 ${JOBS}，源码树 $OWRT_DIR"

# Fix the build clock before anything writes a timestamp, so rebuilding the
# same commit yields the same bytes. Must happen before `make` reads
# include/version.mk or scripts/get_source_date_epoch.sh.
# shellcheck source=scripts/lib-repro.sh
. "$KIT_DIR/scripts/lib-repro.sh"
repro_init || exit 1

# Inject the packages + vendored binaries, then pre-generate the package-info
# cache with one serial defconfig. Skipped when sync.sh just did it (--synced):
# prepare.sh purges tmp/info, so repeating it here throws away a cache that is
# less than a minute old and forces kconfig to re-parse the whole tree again.
prepare_and_normalise() {
	# Re-seed dl/ from the repo's vendored binaries. Idempotent; guarantees the
	# daeuniverse apks are present with the pinned hash before any download
	# runs, so `make download` never contacts their mutable upstream release.
	echo "[4/4] 注入本库的包与 vendor/ 二进制到 dl/"
	_t0=$(now_epoch)
	sh "$KIT_DIR/scripts/prepare.sh" "$OWRT_DIR"
	report_elapsed "注入包与 vendor" "$_t0"

	# Pre-generate the package-info cache serially. A parallel `make -jN` run
	# straight after prepare.sh can race two writers for the same tmp/info/*.tmp
	# file ("mv: No such file or directory", observed 2026-11-28). One serial
	# defconfig populates the cache; later parallel makes only read it.
	#
	# The defconfig result is KEPT (not restored): it is what turns the `select`
	# lines generated from `DEPENDS:=+foo` into real CONFIG_PACKAGE_foo=y
	# entries. Restoring the old .config here dropped every dependency a package
	# had gained since the last config write, and shipped images missing them.
	# lib-config.sh prints the full delta so the change is never silent.
	echo "[4/4] 按当前包集规范化 .config（串行 defconfig）"
	_cfg_prev=$(config_snapshot) || _cfg_prev=""
	# If we are interrupted while defconfig is rewriting .config, put the
	# previous copy back: a half-written .config is worse than a stale one.
	restore_build_cfg() {
		if [ -n "$_cfg_prev" ] && [ -f "$_cfg_prev" ]; then
			echo "[4/4] 被中断 —— 正在从 $_cfg_prev 恢复 .config" >&2
			cp "$_cfg_prev" .config 2>/dev/null || true
		fi
	}
	trap restore_build_cfg HUP INT TERM
	# Both streams go to a log: kconfig reports upstream package-metadata
	# diagnostics (prosody's lua*5.4 deps, the luci-app-weechat recursive
	# dependency) on every run even though nothing is selected. They are inert
	# and not this build's problem, so they are not printed; the text stays in
	# the log.
	_cfg_log="$OWRT_DIR/.buddy-defconfig.log"
	_t0=$(now_epoch)
	if ! make -j1 defconfig >"$_cfg_log" 2>&1; then
		echo "[4/4] defconfig 失败，完整输出如下：" >&2
		sed 's/^/  | /' "$_cfg_log" >&2
		# `|| true`: under `set -e` a failing verbose run would exit here and
		# skip the restore, leaving exactly the half-written .config this guard
		# exists to prevent.
		make -j1 V=s defconfig || true
		restore_build_cfg
		exit 1
	fi
	report_elapsed "defconfig" "$_t0"
	trap - HUP INT TERM
	config_reconcile "$_cfg_prev" "4/4"
}

if [ "$SYNCED" = 1 ]; then
	echo "[4/4] sync 刚注入过包并规范化过 .config —— 跳过重复的注入与 defconfig"
else
	prepare_and_normalise
fi

# Apply the fixed kernel config fragments before any target/linux oldconfig
# runs. This is the suite-style non-interactive mechanism: NETKIT and the two
# x86 options are written explicitly so kernel configuration never prompts.
echo "[4/4] 写入内核配置片段（NETKIT / X86_NATIVE_CPU / X86_SGX）"
_t0=$(now_epoch)
sh "$KIT_DIR/scripts/kernel-config.sh" "$OWRT_DIR"
report_elapsed "内核配置片段" "$_t0"

KERNEL_CHANGED=0
if [ -f .buddy-diy-state.env ]; then
	# Never source build-tree state; read only the whitelisted value.
	_kchanged=$(sed -n 's/^KERNEL_CHANGED=\([01]\)$/\1/p' .buddy-diy-state.env | tail -n 1 || true)
	[ -z "$_kchanged" ] || KERNEL_CHANGED=$_kchanged
fi
if [ "$KERNEL_CHANGED" = 1 ]; then
	echo "[4/4] 内核配置有变化 —— 清理内核构建目录"
	make target/linux/clean || echo "[4/4] 警告：target/linux/clean 失败" >&2
fi

# Normalise the file timestamps inside the package staging directory. Without
# this the apk packages carry the build time of each install rule, so two
# builds of the same commit produced byte-different apks with identical
# contents. The patch is idempotent, so a reused build tree is fine.
echo "[4/4] 归一化 apk 包的 mtime（可复现打包）"
sh "$KIT_DIR/scripts/apk-mtime.sh" "$OWRT_DIR"

echo "[4/4] 下载源码（并行 ${JOBS}）"
_t0=$(now_epoch)
if ! make -j"$JOBS" download; then
	echo "[4/4] 并行下载失败，改用串行 + V=s 重跑以暴露真实错误" >&2
	make -j1 V=s download
fi
report_elapsed "下载源码" "$_t0"

# uutils coreutils (Ubuntu 25.10+/Fedora 42+): `make tools/install` recreates
# staging_dir/host/bin/cp as a symlink to the system cp and undoes the shim
# prepare.sh installed. Run the tool install here, re-apply the shim, and only
# then build -- otherwise every `cp -fpR <pkgdir>/. <root>/` in the package
# install steps fails with "No such file or directory (os error 2)" as soon as
# a package ships an absolute symlink.
if [ "$HOST_CP_UUTILS" = 1 ]; then
	echo "[4/4] 安装宿主工具，然后重新装一次 cp 垫片"
	_t0=$(now_epoch)
	# This used to be `|| true`. A failure here is not cosmetic: without host
	# tools the build dies much later, and without the shim the first package
	# shipping an absolute symlink fails with "cp: No such file or directory".
	# Retry serially once to rule out a parallel-make race, then stop.
	if ! make -j"$JOBS" tools/install >/dev/null 2>&1; then
		echo "[4/4] tools/install 失败，改用串行 + V=s 重跑以暴露错误" >&2
		make -j1 V=s tools/install
	fi
	install_cp_shim "$OWRT_DIR" || {
		echo "[4/4] 错误：cp 垫片装不上；带软链的包一定会编译失败" >&2
		exit 1
	}
	report_elapsed "tools/install" "$_t0"
fi

echo "[4/4] 开始编译固件（并行 ${JOBS}，首次编译通常要 1 小时以上）"
echo "[4/4] OpenWrt 自己的编译输出是英文的，这里不翻译；本脚本的提示都是中文"
_t0=$(now_epoch)
# Never hide a failed pass behind a silent serial retry: a retry can succeed
# with artifacts from a race that nobody verified. Surface the error and let
# the caller choose a clean single-threaded rebuild explicitly.
if ! make -j"$JOBS"; then
	echo "[4/4] 编译失败：上面的错误是真实原因，不会自动串行重跑。" >&2
	echo "[4/4] 需要干净的单线程重建时，用 1 作为并发数重跑本脚本。" >&2
	exit 1
fi
report_elapsed "编译固件" "$_t0"

report_elapsed "第 4 步总计" "$_all_t0"
report_firmware "$OWRT_DIR" "$KIT_DIR"
report_ccache "$OWRT_DIR"
