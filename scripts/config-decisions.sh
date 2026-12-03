#!/bin/sh
# Apply the hand-owned decisions in configs/decisions.config to an OpenWrt
# tree's .config. Must run AFTER `make defconfig`: defconfig does not write
# values that equal the default, so a decision like "luci-ssl-openssl is not
# set" only survives if it is written afterwards.
#
# Every entry point that runs defconfig calls this (03-config.sh,
# 04-build.sh, .github/workflows/build.yml), so a re-exported user.config
# cannot reopen a decision.
#
# Usage: config-decisions.sh <openwrt-dir> [decisions-file]
# Exits non-zero when a decision conflicts with the current selection.
set -eu
KIT_DIR=$(cd "$(dirname "$0")/.." && pwd)
OWRT_DIR=${1:?usage: config-decisions.sh <openwrt-dir> [decisions-file]}
DECISIONS=${2:-$KIT_DIR/configs/decisions.config}

# shellcheck source=scripts/lib-config.sh
. "$KIT_DIR/scripts/lib-config.sh"

config_apply_decisions "$OWRT_DIR" "$DECISIONS"
