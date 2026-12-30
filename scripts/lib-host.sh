#!/bin/sh
# Host toolchain adapter shared by the stage scripts.
#
# Sourced (never executed) by prepare.sh and 04-build.sh. Safe to source more
# than once.

_kit_dir="${KIT_DIR:-$(cd "$(dirname "$0")/.." && pwd)}"

# --- host cp adapter -------------------------------------------------------
# Ubuntu 25.10+ and Fedora 42+ ship uutils coreutils, whose `cp -R` dereferences
# symlinks. OpenWrt installs every package with
# `cp -fpR <pkgdir>/. <root>/`, so a package shipping an absolute symlink
# (oxidns-core's /usr/bin/oxidns -> /etc/oxidns/core/oxidns) makes the host stat
# a path that only exists inside the target root.
#
# OpenWrt's top-level Makefile puts staging_dir/host/bin FIRST on PATH and
# rules.mk rebuilds PATH from TARGET_PATH, so a PATH override does not reach
# the package install rules. The adapter therefore installs at
# staging_dir/host/bin/cp, replacing the symlink to the system cp.
HOST_CP_UUTILS=0
if cp --version 2>/dev/null | grep -q uutils; then
	HOST_CP_UUTILS=1
fi

# install_host_cp <openwrt-dir>
#
# Idempotent. Called after prepare.sh and after any `make tools/install` run,
# which re-creates the symlink to the system cp when its install stamp is
# missing.
install_host_cp() {
	[ "$HOST_CP_UUTILS" = 1 ] || return 0
	[ -n "${1:-}" ] || return 1
	_hb="$1/staging_dir/host/bin"
	_src="$_kit_dir/scripts/host-tools/cp"
	[ -x "$_src" ] || { echo "host-tools: 缺少 $_src" >&2; return 1; }
	mkdir -p "$_hb" || return 1
	if [ -f "$_hb/cp" ] && [ ! -L "$_hb/cp" ] && cmp -s "$_src" "$_hb/cp"; then
		return 0
	fi
	# Remove first: the existing entry is usually a symlink to /usr/bin/cp,
	# and `cp -f` would overwrite the system binary through it.
	rm -f "$_hb/cp" || return 1
	cp -f "$_src" "$_hb/cp" || return 1
	chmod +x "$_hb/cp" || return 1
	echo "host-tools: 已安装宿主 cp 适配器（uutils，保留符号链接）"
}
