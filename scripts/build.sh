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
set -eu
KIT_DIR=$(cd "$(dirname "$0")/.." && pwd)
MODE=${1:?usage: build.sh --all|--stage|--build <openwrt-dir> [args...]}
shift

# For --stage the stage name comes first; for all other modes <openwrt-dir> does.
STAGE=""
if [ "$MODE" = "--stage" ]; then
	STAGE=${1:?usage: build.sh --stage <env|sources|config|build> [openwrt-dir] [args...]}
	shift
fi

# env only installs system packages -- it never touches the source tree.
# Other stages/modes require <openwrt-dir>.
OWRT=""
if [ "$MODE" != "--stage" ] || [ "$STAGE" != "env" ]; then
	OWRT=${1:?usage: build.sh $MODE <openwrt-dir> [args...]}
	shift
fi

case "$MODE" in
	--all)
		sh "$KIT_DIR/scripts/01-env.sh"
		sh "$KIT_DIR/scripts/02-sources.sh" "$OWRT" "$KIT_DIR"
		echo "==> stages 1-2 done. Now create/edit config:"
		echo "    $KIT_DIR/scripts/build.sh --stage config $OWRT menuconfig"
		echo "    (or: --stage config $OWRT from <file>)"
		;;
	--stage)
		case "$STAGE" in
			env)     sh "$KIT_DIR/scripts/01-env.sh" ;;
			sources) sh "$KIT_DIR/scripts/02-sources.sh" "$OWRT" "$KIT_DIR" ;;
			config)  sh "$KIT_DIR/scripts/03-config.sh" "$OWRT" "$@" ;;
			build)   sh "$KIT_DIR/scripts/04-build.sh" "$OWRT" "$@" ;;
			*) echo "unknown stage: $STAGE" >&2; exit 2 ;;
		esac
		;;
	--build)
		sh "$KIT_DIR/scripts/04-build.sh" "$OWRT" "$@"
		;;
	--update)
		sh "$KIT_DIR/scripts/update-build.sh" "$OWRT" "$@"
		;;
	*)
		echo "unknown mode: $MODE" >&2
		exit 2
		;;
esac
