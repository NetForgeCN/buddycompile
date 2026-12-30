#!/bin/sh
# Stage 1: prepare the build environment (run on the build machine).
# Installs the base host dependencies; see the comment below for scope.
set -eu
KIT_DIR=$(cd "$(dirname "$0")/.." && pwd)
# shellcheck source=scripts/lib-report.sh
. "$KIT_DIR/scripts/lib-report.sh"
echo "[1/4] 准备编译环境（安装/校验宿主编译依赖）"

# Host dependencies: the ten packages needed to build the firmware locally.
# honk, dae, nexttrace core, oxidns core and lucky are taken as prebuilt
# upstream binaries, so Rust/zig/Go/clang/llvm are not required on this host.
#
# BPF: configs/user.config sets CONFIG_BPF_TOOLCHAIN_HOST=y, but the selected
# package set does not compile BPF (CONFIG_NEED_BPF_TOOLCHAIN is unset). If a
# BPF-compiling package is selected, install clang >= 12 plus llvm-strip/llc/
# opt/llvm-dis or switch to BPF_TOOLCHAIN_BUILD_LLVM.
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
