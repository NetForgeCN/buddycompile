#!/bin/sh
# Stage 1: prepare the build environment (run ON THE BUILD MACHINE).
# Installs exactly the base deps requested plus the OpenWrt build essentials.
set -eu
echo "[1/4] preparing build environment"

if command -v apt-get >/dev/null 2>&1; then
	SUDO=""
	[ "$(id -u)" -eq 0 ] || SUDO="sudo"
	$SUDO apt-get update -qq
	$SUDO apt-get install -y -qq \
		bzip2 g++ gawk gcc git glibc-source libncurses-dev make unzip \
		flex bison python3 python3-setuptools python3-pyelftools \
		rsync zlib1g-dev libssl-dev libelf-dev file wget ccache \
		gettext build-essential
elif command -v dnf >/dev/null 2>&1; then
	sudo dnf install -y bzip2 gcc-c++ gawk gcc git glibc-source ncurses-devel \
		make unzip flex bison python3 python3-setuptools python3-pyelftools \
		rsync zlib-devel openssl-devel elfutils-libelf-devel file wget ccache
else
	echo "unsupported distro; install build deps manually" >&2
	exit 1
fi

echo "[1/4] done: build environment ready"
