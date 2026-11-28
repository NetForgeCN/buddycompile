#!/bin/sh
# Local firmware build using the user-supplied OpenWrt .config.
#
# Usage:
#   ./scripts/build-local.sh <openwrt-dir> [path/to/your.config]
#
# If no config path is given, configs/user.config in this kit is used.
# With no config present the script refuses to build (components are still
# prepared in the repo; there is no hardcoded package selection).
set -eu

KIT_DIR=$(cd "$(dirname "$0")/.." && pwd)
OWRT_DIR=${1:?usage: build-local.sh <openwrt-dir> [config]}
OWRT_DIR=$(cd "$OWRT_DIR" && pwd)
CFG=${2:-$KIT_DIR/configs/user.config}

if [ ! -s "$CFG" ]; then
	echo "build-local: config not found or empty: $CFG" >&2
	echo "build-local: put your OpenWrt .config there, or pass its path as the 2nd argument." >&2
	exit 1
fi

echo "build-local: kit=$KIT_DIR openwrt=$OWRT_DIR config=$CFG"

cd "$OWRT_DIR"
./scripts/feeds update -a
"$KIT_DIR/scripts/prepare.sh" "$OWRT_DIR"
./scripts/feeds install -a
"$KIT_DIR/scripts/prepare.sh" "$OWRT_DIR"

cp "$CFG" "$OWRT_DIR/.config"
make defconfig

make -j"$(nproc)" download
make -j"$(nproc)" || make -j1 V=s

echo "build-local: firmware in $OWRT_DIR/bin/targets/x86/64/"
