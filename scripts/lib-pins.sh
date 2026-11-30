#!/bin/sh
# Read the pinned OpenWrt revision. Sourced by openwrt-source.sh and
# 02-sources.sh; it only defines variables, so it is safe under `set -eu`.
#
# Usage:  . "$KIT_DIR/scripts/lib-pins.sh"
#         pins_load "$KIT_DIR"
#
# PINS_DIR overrides the location of pins/openwrt.mk (used by the tests, and
# by forks that build against a different release).

pins_load() {
	_pins_kit=${1:?pins_load: kit directory}
	_pins_file=${PINS_DIR:-$_pins_kit/pins}/openwrt.mk
	if [ ! -f "$_pins_file" ]; then
		echo "pins: missing $_pins_file" >&2
		return 1
	fi
	OPENWRT_TAG=$(sed -n 's/^OPENWRT_TAG:=//p' "$_pins_file" | tail -n 1)
	OPENWRT_COMMIT=$(sed -n 's/^OPENWRT_COMMIT:=//p' "$_pins_file" | tail -n 1)
	if [ -z "$OPENWRT_TAG" ]; then
		echo "pins: OPENWRT_TAG missing in $_pins_file" >&2
		return 1
	fi
	case "$OPENWRT_COMMIT" in
		"" | *[!0-9a-f]*)
			echo "pins: OPENWRT_COMMIT must be a hex sha in $_pins_file (got '$OPENWRT_COMMIT')" >&2
			return 1
			;;
	esac
	if [ ${#OPENWRT_COMMIT} -ne 40 ]; then
		echo "pins: OPENWRT_COMMIT must be the full 40-char sha, not '$OPENWRT_COMMIT'" >&2
		return 1
	fi
	export OPENWRT_TAG OPENWRT_COMMIT
}
