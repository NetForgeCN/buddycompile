#!/bin/sh
# Host-toolchain quirks shared by the stage scripts.
#
# Sourced (never executed) from prepare.sh and 04-build.sh. Safe to source more
# than once.

_kit_dir="${KIT_DIR:-$(cd "$(dirname "$0")/.." && pwd)}"

# --- uutils coreutils ------------------------------------------------------
# Ubuntu 25.10+ and Fedora 42+ ship uutils coreutils, whose `cp -R` dereferences
# symlinks. OpenWrt installs every package with
# `cp -fpR <pkgdir>/. <root>/`, so a package that ships an absolute symlink
# (oxidns-core's /usr/bin/oxidns -> /etc/oxidns/core/oxidns) makes the host stat
# a path that only exists inside the target root:
#
#     cp: No such file or directory (os error 2)
#     make[2]: *** [.../stamp/.oxidns-core_installed] Error 1
#
# OpenWrt's own top-level Makefile puts staging_dir/host/bin FIRST on PATH and
# rules.mk rebuilds PATH from TARGET_PATH, so prepending our own directory does
# not survive into the package install rules. The shim therefore has to replace
# staging_dir/host/bin/cp -- which is normally a symlink to the system cp.
HOST_CP_UUTILS=0
if cp --version 2>/dev/null | grep -q uutils; then
	HOST_CP_UUTILS=1
fi

# install_cp_shim <openwrt-dir>
#
# Idempotent. Call it after any `make tools/install` run, because tools/coreutils
# re-creates the symlink to the system cp when its install stamp is missing.
install_cp_shim() {
	[ "$HOST_CP_UUTILS" = 1 ] || return 0
	[ -n "${1:-}" ] || return 1
	_hb="$1/staging_dir/host/bin"
	_src="$_kit_dir/scripts/host-compat/cp"
	[ -x "$_src" ] || { echo "host-compat: missing $_src" >&2; return 1; }
	mkdir -p "$_hb" || return 1
	if [ -f "$_hb/cp" ] && [ ! -L "$_hb/cp" ] && cmp -s "$_src" "$_hb/cp"; then
		return 0
	fi
	# rm first: the existing entry is usually a symlink to /usr/bin/cp, and
	# `cp -f` would try to overwrite the system binary through it.
	rm -f "$_hb/cp" || return 1
	cp -f "$_src" "$_hb/cp" || return 1
	chmod +x "$_hb/cp" || return 1
	echo "host-compat: uutils cp detected — installed the no-dereference shim in staging_dir/host/bin"
}
