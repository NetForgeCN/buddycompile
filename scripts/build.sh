#!/bin/sh
# buddycompile local build driver.
#
# Flow: env -> sources -> config -> build. The config step is deliberately
# interactive/import-based: package selection is always yours, never injected.
#
# Usage (run ON THE BUILD MACHINE):
#   ./scripts/build.sh --all <openwrt-dir>
#       runs stages 1-2, then stops before build so you can do menuconfig.
#   ./scripts/build.sh --stage env
#       install build deps only; no source tree needed.
#   ./scripts/build.sh --stage sources|config|build <openwrt-dir> [args...]
#       run one stage. 'config' passes remaining args to 03-config.sh, e.g.:
#         ./scripts/build.sh --stage config <openwrt-dir> menuconfig
#         ./scripts/build.sh --stage config <openwrt-dir> from ./my.config
#   ./scripts/build.sh --build <openwrt-dir>
#       run stage 4 only (after you've finalized .config).
#   ./scripts/build.sh --update <openwrt-dir> [jobs]
#       one-shot: sync (pull) -> build. .config is reconciled against the
#       current package set and every flipped symbol is reported.
#       No git push credentials needed (for the build machine).
#   ./scripts/update-build.sh --refresh <openwrt-dir> [jobs]
#       (call update-build.sh directly) to additionally refresh all upstream
#       pins + commit/push first -- for a machine with write access to the
#       kit's remote.
#
# Paths are resolved against <kit-dir>: this script cd's there before doing
# anything. The OpenWrt tree belongs OUTSIDE the kit (e.g. `../openwrt`, a
# sibling directory); 02-sources.sh refuses to create one anywhere under it.
set -eu
KIT_DIR=$(cd "$(dirname "$0")/.." && pwd)
# shellcheck source=scripts/lib-report.sh
. "$KIT_DIR/scripts/lib-report.sh"
# Resolve the <openwrt-dir> / <config-file> arguments against the kit, not
# against wherever the shell happens to be: the README runs everything from
# <kit-dir>, and `../openwrt` must always mean "beside the kit". update-build.sh
# already did this; the stages did not, so the same relative path meant two
# different trees depending on which entry point you used.
cd "$KIT_DIR"
MODE=${1:-}
if [ -z "$MODE" ]; then
	cat >&2 <<'EOF'
用法：
  sh scripts/build.sh --all    <openwrt目录>                 # 第 1-2 步，跑完停在 menuconfig 前
  sh scripts/build.sh --stage env                           # 第 1 步：装依赖
  sh scripts/build.sh --stage sources <openwrt目录>         # 第 2 步：拉源码 + 注入包
  sh scripts/build.sh --stage config  <openwrt目录> [动作]  # 第 3 步：menuconfig / from <文件> / show
  sh scripts/build.sh --stage build   <openwrt目录> [并行数] # 第 4 步：下载 + 编译
  sh scripts/build.sh --build  <openwrt目录> [并行数]        # 只重编（不注入、不同步）
  sh scripts/build.sh --update <openwrt目录> [并行数]        # 同步本库 + 编译
EOF
	exit 2
fi
shift

# For --stage the stage name comes first; for all other modes <openwrt-dir> does.
STAGE=""
if [ "$MODE" = "--stage" ]; then
	STAGE=${1:-}
	if [ -z "$STAGE" ]; then
		echo "缺少阶段名：--stage env|sources|config|build" >&2
		exit 2
	fi
	shift
fi

# env only installs system packages -- it never touches the source tree.
# Other stages/modes require <openwrt-dir>.
OWRT=""
if [ "$MODE" != "--stage" ] || [ "$STAGE" != "env" ]; then
	OWRT=${1:-}
	if [ -z "$OWRT" ]; then
		echo "缺少 OpenWrt 源码树路径，例如：sh scripts/build.sh $MODE ../openwrt" >&2
		exit 2
	fi
	shift
fi

# What this invocation actually means, in one sentence, printed before any
# work starts. The stage scripts explain themselves too, but by then the
# operator has already been staring at a silent terminal: say it first.
case "$MODE" in
	--all)
		WHAT="第 1-2 步：安装宿主依赖，拉取 OpenWrt 源码并注入本库的包（跑完停在 menuconfig 前）"
		;;
	--stage)
		case "$STAGE" in
			env) WHAT="第 1 步（共 4 步）：安装/校验宿主编译依赖，幂等，不需要 OpenWrt 目录" ;;
			sources) WHAT="第 2 步（共 4 步）：拉取固定版本的 OpenWrt 源码与 feeds，注入本库全部包" ;;
			config)
				case "${1:-}" in
					menuconfig) WHAT="第 3 步（共 4 步）：打开 menuconfig，选 Target=x86/64 与要装的包" ;;
					from) WHAT="第 3 步（共 4 步）：导入现成 config 作为 .config，再按当前包集补齐依赖" ;;
					show) WHAT="第 3 步（共 4 步）：查看当前 .config 的目标与已选包" ;;
					defconfig) WHAT="第 3 步（共 4 步）：生成一份默认 .config（x86/64 只是起点）" ;;
					*) WHAT="第 3 步（共 4 步）：配置 .config" ;;
				esac
				;;
			build) WHAT="第 4 步（共 4 步）：写入内核配置片段 → 下载源码 → 并行编译固件" ;;
			*) WHAT="未知阶段：$STAGE" ;;
		esac
		;;
	--build) WHAT="只跑编译：用现有 .config 下载源码并编译固件（不注入包、不同步本库）" ;;
	--update) WHAT="一键同步 + 编译：git pull 本库 → 注入包 → 规范化 .config → 下载 → 编译" ;;
	*) WHAT="未知模式：$MODE" ;;
esac

echo "== buddycompile 编译助手 =="
echo "   本次执行：$WHAT"
if [ -n "$OWRT" ]; then
	# Show the tree the way the operator names it: relative to the kit when it
	# lives beside it, absolute otherwise. A machine-specific absolute path in
	# every banner is exactly what the docs avoid.
	case "$OWRT" in
		/*) _owrt_abs=$OWRT ;;
		*) _owrt_abs=$KIT_DIR/$OWRT ;;
	esac
	echo "   源码树：$(path_rel "$KIT_DIR" "$_owrt_abs")"
fi
echo "   开始时间：$(date '+%Y-%m-%d %H:%M:%S')"
echo

_all_t0=$(now_epoch)

case "$MODE" in
	--all)
		sh "$KIT_DIR/scripts/01-env.sh"
		sh "$KIT_DIR/scripts/02-sources.sh" "$OWRT" "$KIT_DIR"
		echo
		echo "== 第 1-2 步完成。下一步选包："
		echo "   sh scripts/build.sh --stage config $OWRT menuconfig"
		echo "   （或导入现成配置：--stage config $OWRT from <文件>）"
		;;
	--stage)
		case "$STAGE" in
			env)     sh "$KIT_DIR/scripts/01-env.sh" ;;
			sources) sh "$KIT_DIR/scripts/02-sources.sh" "$OWRT" "$KIT_DIR" ;;
			config)  sh "$KIT_DIR/scripts/03-config.sh" "$OWRT" "$@" ;;
			build)   sh "$KIT_DIR/scripts/04-build.sh" "$OWRT" "$@" ;;
			*) echo "未知阶段：$STAGE" >&2; exit 2 ;;
		esac
		;;
	--build)
		sh "$KIT_DIR/scripts/04-build.sh" "$OWRT" "$@"
		;;
	--update)
		sh "$KIT_DIR/scripts/update-build.sh" "$OWRT" "$@"
		;;
	*)
		echo "未知模式：$MODE" >&2
		exit 2
		;;
esac

echo
report_elapsed "整条命令" "$_all_t0"
