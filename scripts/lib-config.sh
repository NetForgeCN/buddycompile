#!/bin/sh
# Shared .config reconciliation helpers. Sourced by 04-build.sh and sync.sh;
# not meant to be executed on its own.
#
# Why this exists
# ---------------
# `make defconfig` is mandatory before any step that CONSUMES .config, because
# it is the only thing that regenerates tmp/.config-package.in from the current
# package set. Two kinds of change are invisible to the build until it runs:
#
#   1. packages added/removed by prepare.sh (vendored sources, renamed dirs);
#   2. new dependencies inside a package Makefile -- `DEPENDS:=+foo` becomes a
#      kconfig `select PACKAGE_foo` in the generated Config.in.
#
# The previous design snapshotted .config, ran defconfig only to warm the
# package-info cache, then restored the snapshot byte-for-byte. That discards
# exactly the `select`s from (2), so a package that gained a hard dependency
# silently produced an image WITHOUT that dependency. Observed 2026-11-29:
# luci-app-oxidns gained `+coreutils-stat`, defconfig proposed
# CONFIG_PACKAGE_coreutils-stat=y, the restore dropped it, and the shipped
# image had no `stat` -- the LuCI credential page failed at runtime.
#
# Policy: the defconfig result is authoritative. 03-config.sh already works
# this way (`cp user.config .config; make defconfig` and keep the result), so
# every entry point now agrees. Changes are never applied silently: every
# symbol that flips is printed, and the pre-defconfig copy is left on disk.

# Snapshot the current .config. Prints the snapshot path, or nothing when no
# .config exists yet. Caller owns cleanup only when reconcile is not run.
config_snapshot() {
	_snap=$(mktemp) || return 1
	if [ -f .config ]; then
		cp .config "$_snap" || { rm -f "$_snap"; return 1; }
	fi
	printf '%s\n' "$_snap"
}

# kconfig prints diagnostics about the PACKAGE METADATA on every run, whether
# or not the packages involved are selected:
#
#   WARNING: Makefile 'package/feeds/packages/prosody/Makefile' has a
#            dependency on 'luafilesystem5.4', which does not exist
#   tmp/.config-package.in:65977:error: recursive dependency detected!
#           symbol PACKAGE_luci-app-weechat depends on PACKAGE_weechat-full
#           symbol PACKAGE_weechat-full depends on PACKAGE_weechat-minimal
#           symbol PACKAGE_weechat-minimal is selected by PACKAGE_luci-app-weechat
#
# Both are upstream feed bugs (a Lua 5.4 rename prosody never followed, and the
# luci-app-weechat `+weechat` PROVIDES cycle). Confirmed 2026-12-03 on
# v25.12.6: `make defconfig` still exits 0 and leaves .config byte-identical,
# because the symbols involved are all `n`. They are inert -- but they arrive on
# stderr, unbidden, in the middle of a healthy build, and "error:" reads like
# the build died. Every defconfig call site therefore redirects both streams to
# this log and reports one line; the raw text stays one `cat` away.
# Usage: config_report_kconfig_noise <log-file> [label]
config_report_kconfig_noise() {
	_noise_log=$1
	_noise_label=${2:-config}
	[ -n "$_noise_log" ] && [ -f "$_noise_log" ] || return 0
	_warn=$(grep -c '^WARNING: Makefile ' "$_noise_log" 2>/dev/null || true)
	_err=$(grep -cE '^tmp/\.config-package\.in:[0-9]+:error: recursive dependency detected!' \
		"$_noise_log" 2>/dev/null || true)
	_warn=${_warn:-0}
	_err=${_err:-0}
	if [ "$_warn" -eq 0 ] && [ "$_err" -eq 0 ]; then
		return 0
	fi
	echo "[$_noise_label] kconfig reported $_warn metadata warning(s) and $_err recursive-dependency error(s)"
	echo "[$_noise_label] both come from upstream package Makefiles, are printed regardless of what is"
	echo "[$_noise_label] selected, and do not fail defconfig (.config kept as-is) — full text:"
	echo "[$_noise_label]   $_noise_log"
	return 0
}

# _cfg_print_capped <file> <prefix>
_cfg_print_capped() {
	_file=$1
	_prefix=$2
	_total=$(wc -l < "$_file" | tr -d ' ')
	if [ "$_total" -gt 20 ]; then
		sed -n '1,20p' "$_file" | sed "s/^/$_prefix/"
		echo "${_prefix}... and $((_total - 20)) more"
	else
		sed "s/^/$_prefix/" "$_file"
	fi
}

# Compare the post-defconfig .config with the snapshot and report the delta.
# Keeps the defconfig result: it carries the dependency `select`s we need.
# Usage: config_reconcile <snapshot-path> <label>
config_reconcile() {
	_snap=$1
	_label=${2:-config}
	[ -n "$_snap" ] && [ -f "$_snap" ] || return 0
	if cmp -s "$_snap" .config; then
		rm -f "$_snap"
		return 0
	fi

	_added=$(mktemp)
	_dropped=$(mktemp)
	# NOTE: OpenWrt symbol names contain hyphens (CONFIG_PACKAGE_coreutils-stat),
	# so the character class must include '-'. Without it the comparison sees
	# no symbols at all and silently reports "no change".
	# Symbols the user had on that defconfig no longer turns on.
	awk '
		FNR == NR { if ($0 ~ /^CONFIG_[A-Za-z0-9_-]+=y$/) new[$0] = 1; next }
		$0 ~ /^CONFIG_[A-Za-z0-9_-]+=y$/ { if (!($0 in new)) print }
	' .config "$_snap" > "$_dropped"
	# Symbols defconfig turned on that the user did not have.
	awk '
		FNR == NR { if ($0 ~ /^CONFIG_[A-Za-z0-9_-]+=y$/) old[$0] = 1; next }
		$0 ~ /^CONFIG_[A-Za-z0-9_-]+=y$/ { if (!($0 in old)) print }
	' "$_snap" .config > "$_added"

	_n_add=$(wc -l < "$_added" | tr -d ' ')
	_n_drop=$(wc -l < "$_dropped" | tr -d ' ')

	if [ "$_n_add" -eq 0 ] && [ "$_n_drop" -eq 0 ]; then
		# Only comments, ordering or `is not set` lines moved: nothing that
		# changes the image. Drop the snapshot.
		rm -f "$_snap" "$_added" "$_dropped"
		return 0
	fi

	echo "[$_label] .config reconciled against the current package set"
	if [ "$_n_add" -gt 0 ]; then
		echo "[$_label]   +$_n_add enabled (new selection or dependency):"
		_cfg_print_capped "$_added" '  + '
	fi
	if [ "$_n_drop" -gt 0 ]; then
		echo "[$_label]   -$_n_drop no longer enabled:"
		_cfg_print_capped "$_dropped" '  - '
		echo "[$_label] WARNING: defconfig disabled the selection(s) above." >&2
		echo "[$_label] WARNING: review with '03-config.sh <dir> menuconfig' before releasing this image." >&2
	fi
	echo "[$_label] keeping the defconfig result; pre-defconfig copy kept at $_snap"
	rm -f "$_added" "$_dropped"
	return 0
}
