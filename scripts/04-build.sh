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

# Pre-generate the package-info cache serially. A parallel `make -jN` run
# straight after prepare.sh can race two writers for the same tmp/info/*.tmp
# file ("mv: No such file or directory", observed 2026-11-28). One serial
# defconfig populates the cache; later parallel makes only read it. Restore
# .config byte-for-byte afterwards so package selection is never changed here.
echo "[4/4] normalizing config against current package set (serial defconfig)"
_cfg=$(mktemp)
cp .config "$_cfg"
# Restore the user's exact .config on any exit or signal, not just the paths
# that happen to be spelled out below.
restore_build_cfg() {
	if ! cmp -s "$_cfg" .config 2>/dev/null; then
		echo "[4/4] restoring .config" >&2
		cp "$_cfg" .config
	fi
	rm -f "$_cfg"
}
trap restore_build_cfg EXIT HUP INT TERM
if ! make -j1 defconfig >/dev/null; then
	echo "[4/4] defconfig failed — re-running with V=s to reveal the error" >&2
	make -j1 V=s defconfig
	exit 1
fi
trap - EXIT HUP INT TERM
restore_build_cfg

echo "[4/4] downloading sources (jobs=$JOBS)"
if ! make -j"$JOBS" download; then
	echo "[4/4] parallel download failed — retrying serially (V=s) to reveal the real error" >&2
	make -j1 V=s download
fi

echo "[4/4] building firmware"
make -j"$JOBS" || make -j1 V=s

echo "[4/4] done: images in $OWRT_DIR/bin/targets/"
