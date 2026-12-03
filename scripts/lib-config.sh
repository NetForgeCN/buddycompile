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

# Apply configs/decisions.config to .config, AFTER defconfig.
#
# configs/user.config is a diffconfig EXPORT: it can only carry values that
# differ from the default. A decision that IS the default (luci-ssl-openssl
# stays off) is therefore unwritable there -- every re-export deletes it,
# which is exactly what happened on 2026-12-01 and again on 2026-12-03.
# Decisions live in their own file and are re-applied here instead, so the
# guarantee no longer depends on how user.config was produced.
#
# A decision is an assertion: when .config already contradicts it, that is a
# real selection conflict (some package started selecting the symbol) and the
# build must stop instead of quietly shipping the opposite.
#
# Usage: config_apply_decisions <openwrt-dir> <decisions-file>
# Prints one line per applied decision; returns 1 if any decision conflicts.
config_apply_decisions() {
	_cd_dir=${1:-.}
	_cd_file=${2:-}
	[ -n "$_cd_file" ] || {
		echo "config_apply_decisions: decisions file argument required" >&2
		return 1
	}
	[ -f "$_cd_dir/.config" ] || {
		echo "config_apply_decisions: no .config in $_cd_dir" >&2
		return 1
	}
	[ -f "$_cd_file" ] || {
		echo "config_apply_decisions: missing $_cd_file" >&2
		return 1
	}

	_cd_rc=0
	while IFS= read -r _cd_line || [ -n "$_cd_line" ]; do
		case "$_cd_line" in
			'# CONFIG_'*' is not set')
				# `sed` rather than ${var#pattern}: the pattern carries both
				# a leading '#' and a trailing space-delimited suffix, and
				# quoting inside ${} is not portable across /bin/sh.
				_cd_sym=$(printf '%s\n' "$_cd_line" \
					| sed -e 's/^# CONFIG_//' -e 's/ is not set$//')
				_cd_want="# CONFIG_$_cd_sym is not set"
				;;
			CONFIG_*=*)
				_cd_sym=$(printf '%s\n' "$_cd_line" | sed -e 's/^CONFIG_//' -e 's/=.*$//')
				_cd_want=$_cd_line
				;;
			*)
				continue
				;;
		esac
		[ -n "$_cd_sym" ] || continue

		# Already exactly as decided: nothing to do (keeps us idempotent).
		if grep -qxF "$_cd_want" "$_cd_dir/.config"; then
			continue
		fi

		# The symbol is present with a different value: refuse, do not append
		# a second line for the same symbol -- that would leave kconfig to
		# pick by file order.
		if grep -qE "^CONFIG_${_cd_sym}=" "$_cd_dir/.config" \
			|| grep -qxF "# CONFIG_${_cd_sym} is not set" "$_cd_dir/.config"; then
			echo "config_apply_decisions: CONFLICT: $_cd_sym is already set differently in $_cd_dir/.config" >&2
			echo "config_apply_decisions: decision says: $_cd_want" >&2
			echo "config_apply_decisions: fix the package selection, or change $_cd_file deliberately" >&2
			_cd_rc=1
			continue
		fi

		printf '%s\n' "$_cd_want" >> "$_cd_dir/.config"
		echo "config decisions: applied $_cd_want"
	done < "$_cd_file"
	return "$_cd_rc"
}
