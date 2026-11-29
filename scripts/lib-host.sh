#!/bin/sh
# Host-toolchain quirks shared by the stage scripts.
#
# Sourced (never executed) from 02-sources.sh and 04-build.sh so every `make`
# run inherits the adjustments. Safe to source more than once.

# --- uutils coreutils ------------------------------------------------------
# Ubuntu 25.10+ and Fedora 42+ ship uutils coreutils, whose `cp -R` dereferences
# symlinks. OpenWrt installs packages with `cp -fpR <pkgdir>/. <root>/`, so any
# package shipping an absolute symlink makes the build stop with
# "cp: No such file or directory (os error 2)" -- the host has no such path.
# Drop a shim in front of PATH that restores GNU's no-dereference default.
_kit_dir="${KIT_DIR:-$(cd "$(dirname "$0")/.." && pwd)}"
if cp --version 2>/dev/null | grep -q uutils; then
	_compat_dir="$_kit_dir/scripts/host-compat"
	if [ -x "$_compat_dir/cp" ]; then
		case ":${PATH}:" in
			*":$_compat_dir:"*) ;;
			*)
				PATH="$_compat_dir:${PATH}"
				export PATH
				echo "host-compat: uutils cp detected — using the no-dereference shim"
				;;
		esac
	fi
fi
unset _kit_dir _compat_dir
