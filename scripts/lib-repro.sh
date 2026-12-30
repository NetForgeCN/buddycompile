#!/bin/sh
# Reproducible-build environment, shared by 04-build.sh and CI.
#
# SOURCE_DATE_EPOCH is set from this kit's commit time (or an explicit caller
# value) so OpenWrt's version string, build stamps and archives stay stable
# across rebuilds. GZIP=-n removes filename/mtime headers gzip would otherwise
# write.
#
# Usage:
#   local build: . scripts/lib-repro.sh && repro_init
#   CI:          sh scripts/repro-env.sh >> "$GITHUB_ENV"
#
# This file defines functions and is meant to be sourced; scripts/repro-env.sh
# is its executable counterpart.
set -u

# Print the epoch this build should use. Explicit caller value wins so a
# rebuild of an old image can be verified with SOURCE_DATE_EPOCH=<old>.
repro_epoch() {
	if [ -n "${SOURCE_DATE_EPOCH:-}" ]; then
		case "$SOURCE_DATE_EPOCH" in
			''|*[!0-9]*)
				echo "repro: SOURCE_DATE_EPOCH 必须是整数，当前是：$SOURCE_DATE_EPOCH" >&2
				return 1
				;;
		esac
		printf '%s\n' "$SOURCE_DATE_EPOCH"
		return 0
	fi
	# KIT_DIR is set by every caller; fall back to this file's parent for the
	# standalone --env invocation.
	_kit=${KIT_DIR:-$(cd "$(dirname "$0")/.." && pwd)}
	_epoch=$(git -C "$_kit" log -1 --format=%ct 2>/dev/null || true)
	case "${_epoch:-}" in
		''|*[!0-9]*)
			# Not a git checkout (or a tarball export): use the earliest
			# timestamp a zip/gzip can represent rather than "now", because
			# "now" is exactly the non-reproducibility we are removing.
			_epoch=315532800
			;;
	esac
	printf '%s\n' "$_epoch"
}

# Export the environment for the current shell. Prints what it decided so the
# value shows up in build logs and can be compared across runs.
repro_init() {
	_epoch=$(repro_epoch) || return 1
	SOURCE_DATE_EPOCH=$_epoch
	export SOURCE_DATE_EPOCH
	GZIP=${GZIP:--n}
	export GZIP
	echo "[repro] 构建时钟 SOURCE_DATE_EPOCH=$SOURCE_DATE_EPOCH GZIP=$GZIP"
}
