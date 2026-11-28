#!/bin/sh
# Stage 4: download sources and build the firmware. Run ON THE BUILD MACHINE.
# Requires a .config produced by 03-config.sh.
set -eu
OWRT_DIR=${1:?usage: 04-build.sh <openwrt-dir>}
JOBS=${2:-$(nproc)}
OWRT_DIR=$(cd "$OWRT_DIR" && pwd)
KIT_DIR=$(cd "$(dirname "$0")/.." && pwd)
cd "$OWRT_DIR"

[ -f .config ] || { echo "no .config — run 03-config.sh first" >&2; exit 1; }

# Re-seed dl/ from the repo's vendored binaries. Idempotent; guarantees the
# daeuniverse apks are present with the pinned hash before any download runs,
# so `make download` never needs to contact their mutable upstream release.
sh "$KIT_DIR/scripts/prepare.sh" "$OWRT_DIR"

echo "[4/4] downloading sources (jobs=$JOBS)"
if ! make -j"$JOBS" download; then
	echo "[4/4] parallel download failed — retrying serially (V=s) to reveal the real error" >&2
	make -j1 V=s download
fi

echo "[4/4] building firmware"
make -j"$JOBS" || make -j1 V=s

echo "[4/4] done: images in $OWRT_DIR/bin/targets/"
