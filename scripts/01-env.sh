#!/bin/sh
# Stage 1: prepare the build environment (run ON THE BUILD MACHINE).
# Installs exactly the base deps requested plus the OpenWrt build essentials.
set -eu
echo "[1/4] preparing build environment"

# Base deps requested by the user, plus OpenWrt build essentials.
# Keep this list in sync with build.yml's "Install build dependencies" step.
# clang/llvm are required by CONFIG_BPF_TOOLCHAIN_HOST (used by the config);
# CI gets them from the runner image, so install them explicitly here.
DEPS="bzip2 gawk git glibc-source libncurses-dev make unzip \
      flex bison python3 python3-setuptools rsync zlib1g-dev libssl-dev \
      libelf-dev file wget ccache gettext build-essential clang llvm"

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
