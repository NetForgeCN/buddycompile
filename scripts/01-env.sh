#!/bin/sh
# Stage 1: prepare the build environment (run ON THE BUILD MACHINE).
# Installs exactly the base deps the owner agreed on; see the comment below for
# what is deliberately NOT here.
set -eu
KIT_DIR=$(cd "$(dirname "$0")/.." && pwd)
# shellcheck source=scripts/lib-report.sh
. "$KIT_DIR/scripts/lib-report.sh"
echo "[1/4] 准备编译环境（安装/校验宿主编译依赖）"

# Host dependencies -- deliberately short (owner's decision, 2026-12-03).
#
# This kit never compiles honk or dae: both are re-packed from the official
# openwrt-25.12.6 x86_64 apks QiuSimons publishes, so upstream's build-time
# requirements do not apply to this machine at all:
#
#   honk-core : Rust, zig, bpf-linker, cargo-zigbuild, clang, llvm, file
#   dae (kdae): Go >= 1.26.10 (or GOTOOLCHAIN=auto), clang, llvm-strip, file
#
# None of those are installed or checked here. A build without them was
# verified end to end on 2026-12-03 ("make[2] checksum" -> images produced),
# which is why the list stops at ten packages. If a change ever starts building
# either component from source, that is the list to bring back -- not a list to
# keep "just in case": a stale clang/zig on the host only hides which toolchain
# the build is really using.
#
# BPF toolchain: configs/user.config sets CONFIG_BPF_TOOLCHAIN_HOST=y, i.e. "use
# the host's LLVM for eBPF". Nothing in the current package set compiles BPF
# (CONFIG_NEED_BPF_TOOLCHAIN is unset; only uspot and tcp-in-udp include
# bpf.mk), so no host clang is needed today. Selecting one of those again needs
# clang >= 12 plus llvm-strip/llc/opt/llvm-dis on the host, or switch that
# option to BPF_TOOLCHAIN_BUILD_LLVM.
DEPS="bzip2 g++ gawk gcc git glibc-source libncurses-dev make unzip ccache"

# Check what is missing first -- if everything is present, no sudo needed.
MISSING=""
for p in $DEPS; do
	dpkg -s "$p" >/dev/null 2>&1 || MISSING="$MISSING $p"
done

_t0=$(now_epoch)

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
			echo "当前不是 root，也没有 sudo：请手工安装这些包：$MISSING" >&2
			exit 1
		fi
	fi
	echo "[1/4] 缺少这些包，开始安装：$MISSING"
	if command -v apt-get >/dev/null 2>&1; then
		$SUDO apt-get update -qq
		# shellcheck disable=SC2086
		$SUDO apt-get install -y -qq $MISSING
	elif command -v dnf >/dev/null 2>&1; then
		# Debian package names -> RPM equivalents.
		RPM=$(printf '%s\n' $MISSING | sed \
			-e 's/^glibc-source$/glibc-headers/' \
			-e 's/^libncurses-dev$/ncurses-devel/' \
			-e 's/^g++$/gcc-c++/' \
			| sort -u | tr '\n' ' ')
		# shellcheck disable=SC2086
		$SUDO dnf install -y $RPM
	else
		echo "不认识这个发行版；请手工安装这些包：$MISSING" >&2
		exit 1
	fi
	echo "[1/4] 依赖安装完成"
else
	echo "[1/4] 所需依赖都已安装，无需操作"
fi

report_elapsed "依赖检查/安装" "$_t0"
echo "[1/4] 完成：编译环境就绪（本步骤不需要 OpenWrt 源码树）"
