#!/bin/sh
# Stage 1: prepare the build environment (run ON THE BUILD MACHINE).
# Installs exactly the base deps requested plus the OpenWrt build essentials.
set -eu
echo "[1/4] preparing build environment"

# Base deps requested by the user, plus OpenWrt build essentials.
DEPS="bzip2 g++ gawk gcc git glibc-source libncurses-dev make unzip \
      flex bison python3 python3-setuptools rsync zlib1g-dev libssl-dev \
      libelf-dev file wget ccache gettext build-essential"

# Check what is missing first — if everything is present, no sudo needed.
MISSING=""
for p in $DEPS; do
	dpkg -s "$p" >/dev/null 2>&1 || MISSING="$MISSING $p"
done

if [ -n "$MISSING" ]; then
	echo "missing packages:$MISSING"
	if command -v apt-get >/dev/null 2>&1; then
		SUDO=""
		[ "$(id -u)" -eq 0 ] || SUDO="sudo -n"
		$SUDO apt-get update -qq
		# shellcheck disable=SC2086
		$SUDO apt-get install -y -qq $MISSING
	elif command -v dnf >/dev/null 2>&1; then
		# shellcheck disable=SC2086
		sudo -n dnf install -y $MISSING
	else
		echo "unsupported distro; install build deps manually: $MISSING" >&2
		exit 1
	fi
else
	echo "all build dependencies already installed"
fi

echo "[1/4] done: build environment ready"
