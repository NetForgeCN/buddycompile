#!/bin/sh
# Stage 1: prepare the build environment (run ON THE BUILD MACHINE).
# Installs exactly the base deps requested plus the OpenWrt build essentials.
set -eu
echo "[1/4] preparing build environment"

# Host dependencies -- deliberately short (owner's decision, 2026-12-03).
#
# This kit never compiles honk or dae: both are re-packed from the official
# openwrt-25.12.6 x86_64 apks QiuSimons publishes, so upstream's build-time
# requirements do not apply to this machine at all:
#
#   honk-core : Rust, zig, bpf-linker, cargo-zigbuild, clang, llvm, file
#   dae (kdae): Go >= 1.26.10 (or GOTOOLCHAIN=auto), clang, llvm-strip, file
#
# None of those are installed or checked here. If a change ever starts building
# either from source, that is the list to bring back -- not a list to keep
# "just in case": a stale clang/zig on the host only hides which toolchain the
# build is really using.
DEPS="bzip2 g++ gawk gcc git glibc-source libncurses-dev make unzip ccache"

# Parked 2026-12-03 pending the owner's decision -- uncomment what you want this
# script to install and verify again:
#
#   flex bison python3 python3-setuptools rsync zlib1g-dev libssl-dev
#   libelf-dev wget gettext build-essential
#
# OpenWrt's own docs ask for several of these on a CLEAN machine (flex/bison for
# the kernel, python3 for scripts/, libssl-dev + zlib1g-dev + libelf-dev for
# host tools, gettext for NLS). The current build machine has them already, so
# parking them only means this script stops checking for them.
#
# BPF toolchain: configs/user.config sets CONFIG_BPF_TOOLCHAIN_HOST=y, i.e. "use
# the host's LLVM for eBPF". Nothing in the current package set compiles BPF
# (CONFIG_NEED_BPF_TOOLCHAIN is unset; only uspot and tcp-in-udp include
# bpf.mk), so no host clang is needed today. Selecting one of those again needs
# clang >= 12 plus llvm-strip/llc/opt/llvm-dis on the host, or switch that
# option to BPF_TOOLCHAIN_BUILD_LLVM.

# Check what is missing first — if everything is present, no sudo needed.
MISSING=""
for p in $DEPS; do
	dpkg -s "$p" >/dev/null 2>&1 || MISSING="$MISSING $p"
done

if [ -n "$MISSING" ]; then
	# Resolve a privilege-escalation prefix. `sudo -n` fails outright on hosts
	# without passwordless sudo -- fall back to plain `sudo` so it can prompt.
	SUDO=""
	if [ "$(id -u)" -ne 0 ]; then
		if command -v sudo >/dev/null 2>&1; then
			if sudo -n true >/dev/null 2>&1; then
				SUDO="sudo -n"
			else
				SUDO="sudo"
			fi
		else
			echo "not root and sudo not available; install build deps manually: $MISSING" >&2
			exit 1
		fi
	fi
	echo "missing packages:$MISSING"
	if command -v apt-get >/dev/null 2>&1; then
		$SUDO apt-get update -qq
		# shellcheck disable=SC2086
		$SUDO apt-get install -y -qq $MISSING
	elif command -v dnf >/dev/null 2>&1; then
		# Debian package names -> RPM equivalents. Several Debian-only names
		# have no dnf counterpart; map them before installing.
		RPM=$(printf '%s\n' $MISSING | sed \
			-e 's/^glibc-source$/glibc-headers/' \
			-e 's/^libncurses-dev$/ncurses-devel/' \
			-e 's/^libssl-dev$/openssl-devel/' \
			-e 's/^libelf-dev$/elfutils-libelf-devel/' \
			-e 's/^zlib1g-dev$/zlib-devel/' \
			-e 's/^python3-setuptools$/python3-setuptools/' \
			| sort -u | tr '\n' ' ')
		# shellcheck disable=SC2086
		$SUDO dnf install -y $RPM
	else
		echo "unsupported distro; install build deps manually: $MISSING" >&2
		exit 1
	fi
else
	echo "all build dependencies already installed"
fi

echo "[1/4] done: build environment ready"
