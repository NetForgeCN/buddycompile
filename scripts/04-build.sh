#!/bin/sh
# Stage 4: download sources and build the firmware. Run ON THE BUILD MACHINE.
# Requires a .config produced by 03-config.sh.
set -eu
OWRT_DIR=${1:?usage: 04-build.sh <openwrt-dir>}
JOBS=${2:-$(nproc)}
OWRT_DIR=$(cd "$OWRT_DIR" && pwd)
cd "$OWRT_DIR"

[ -f .config ] || { echo "no .config — run 03-config.sh first" >&2; exit 1; }

echo "[4/4] downloading sources (jobs=$JOBS)"
make -j"$JOBS" download

echo "[4/4] building firmware"
make -j"$JOBS" || make -j1 V=s

echo "[4/4] done: images in $OWRT_DIR/bin/targets/"
