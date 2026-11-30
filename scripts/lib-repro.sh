#!/bin/sh
# Reproducible-build environment, shared by 04-build.sh and the CI workflow.
#
# Why this exists
# ---------------
# OpenWrt embeds timestamps in a lot of places: package build stamps, the
# version string derived from the git commit date, gzip headers inside image
# archives. Two builds of the same commit therefore used to differ, which makes
# "did someone tamper with this image?" impossible to answer and breaks the
# habit of pinning bytes by SHA-256 everywhere else in this repo.
#
# Setting SOURCE_DATE_EPOCH to the commit time of THIS kit fixes the clock for
# every step that honours it (OpenWrt's own scripts/get_source_date_epoch.sh
# respects the variable when it is already exported). GZIP=-n removes the
# filename/mtime header gzip would otherwise write; OpenWrt already passes -n
# in most image rules, this is the belt for the remaining call sites.
#
# Usage
#   local build: . scripts/lib-repro.sh && repro_init
#   CI:          sh scripts/repro-env.sh >> "$GITHUB_ENV"
#
# This file only defines functions and is meant to be sourced. The executable
# entry point lives in scripts/repro-env.sh, because a sourced script inherits
# the caller's $0 and positional parameters -- zsh even rewrites $0 to this
# file's name -- so no in-file "am I being executed?" test is reliable.
set -u

# Print the epoch this build should use. Explicit caller value wins so a
# rebuild of an old image can be verified with SOURCE_DATE_EPOCH=<old>.
repro_epoch() {
	if [ -n "${SOURCE_DATE_EPOCH:-}" ]; then
		case "$SOURCE_DATE_EPOCH" in
			''|*[!0-9]*)
				echo "repro: SOURCE_DATE_EPOCH must be an integer: $SOURCE_DATE_EPOCH" >&2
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
	echo "[repro] SOURCE_DATE_EPOCH=$SOURCE_DATE_EPOCH GZIP=$GZIP"
}
