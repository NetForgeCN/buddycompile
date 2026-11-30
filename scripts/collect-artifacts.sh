#!/bin/sh
# Collect the firmware artifacts from an OpenWrt build tree and write checksums.
#
#   scripts/collect-artifacts.sh <openwrt-dir> <out-dir>
#
# Two things this fixes:
#
# 1. The inline version wrote its checksum list *inside* the directory it was
#    about to scan, so the shell created the file first, `find` hashed it while
#    it was still empty, and the published list carried an entry for itself
#    computed over zero bytes.
# 2. It was called SHA256SUMS, while OpenWrt ships its own `sha256sums` in the
#    same directory. On a case-insensitive filesystem (macOS) those are the
#    same path, so writing ours silently replaced upstream's. The aggregated
#    list is therefore SHA256SUMS.all, which collides with nothing.
set -eu
OWRT_DIR=${1:?usage: collect-artifacts.sh <openwrt-dir> <out-dir>}
OUT_DIR=${2:?usage: collect-artifacts.sh <openwrt-dir> <out-dir>}
[ -d "$OWRT_DIR/bin" ] || {
	echo "collect: $OWRT_DIR/bin is missing - nothing was built" >&2
	exit 1
}

if command -v sha256sum >/dev/null 2>&1; then
	SHA="sha256sum"
else
	SHA="shasum -a 256"
fi

rm -rf "$OUT_DIR"
mkdir -p "$OUT_DIR/packages"
if [ -d "$OWRT_DIR/bin/packages" ]; then
	cp -a "$OWRT_DIR/bin/packages/." "$OUT_DIR/packages/"
fi

found=0
for f in "$OWRT_DIR"/bin/targets/x86/64/*; do
	[ -e "$f" ] || continue
	case "$f" in
		*.img | *.img.gz | *kernel.bin | *rootfs.tar.gz | *manifest | *buildinfo | *sha256sums | *profiles.json)
			cp -a "$f" "$OUT_DIR/"
			found=1
			;;
	esac
done
[ "$found" -eq 1 ] || {
	echo "collect: no firmware image in $OWRT_DIR/bin/targets/x86/64" >&2
	exit 1
}

# Build the list outside the tree, then move it in: the redirection must not
# create the file that find is about to hash.
list=$(mktemp "${TMPDIR:-/tmp}/buddy-sha256sums.XXXXXX")
trap 'rm -f "$list"' EXIT HUP INT TERM
(
	cd "$OUT_DIR"
	find . -type f ! -name SHA256SUMS.all -print0 | sort -z | xargs -0 $SHA
) > "$list"
if [ ! -s "$list" ]; then
	echo "collect: nothing to checksum" >&2
	exit 1
fi
mv "$list" "$OUT_DIR/SHA256SUMS.all"
trap - EXIT HUP INT TERM

# Verify what we are about to upload instead of discovering a truncated copy
# on the other side.
if ! (
	cd "$OUT_DIR"
	$SHA -c SHA256SUMS.all >/dev/null
); then
	echo "collect: SHA256SUMS.all does not verify - refusing to publish" >&2
	exit 1
fi

echo "collect: $(wc -l < "$OUT_DIR/SHA256SUMS.all") files in $OUT_DIR"
ls -lh "$OUT_DIR"
