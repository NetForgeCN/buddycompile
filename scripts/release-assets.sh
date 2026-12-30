#!/bin/sh
# Select the firmware images for a GitHub Release and write SHA256SUMS.release.
#
# The build artifact keeps the whole apk feed for use as a local package repo;
# a Release only ships the images plus their checksums. The checksum list is
# recomputed over exactly the published file set so `sha256sum -c` always
# verifies for the downloader.
#
#   scripts/release-assets.sh <artifacts-dir> <out-dir>
set -eu

SCRIPT_DIR=$(cd "$(dirname "$0")" && pwd)
# shellcheck source=scripts/lib-path.sh
. "$SCRIPT_DIR/lib-path.sh"

SRC=${1:?usage: release-assets.sh <artifacts-dir> <out-dir>}
OUT=${2:?usage: release-assets.sh <artifacts-dir> <out-dir>}
[ -d "$SRC" ] || {
	echo "release-assets: $SRC is not a directory" >&2
	exit 1
}
# OUT is wiped before use; reject root, symlinks and any path aliasing SRC.
case "$OUT" in
	/ | /*/) echo "release-assets: refusing to use '$OUT' as the output" >&2; exit 1 ;;
esac
[ ! -L "$OUT" ] || {
	echo "release-assets: refusing to use a symlink as the output" >&2
	exit 1
}
SRC_ABS=$(cd "$SRC" && pwd -P)
OUT_ABS=$(canonical_path "$OUT")
case "$OUT_ABS/" in
	"$SRC_ABS"/*) echo "release-assets: input and output must differ (output is inside the input)" >&2; exit 1 ;;
esac
case "$SRC_ABS/" in
	"$OUT_ABS"/*) echo "release-assets: input and output must differ (output is an ancestor of the input)" >&2; exit 1 ;;
esac
[ "$SRC_ABS" != "$OUT_ABS" ] || {
	echo "release-assets: input and output must differ" >&2
	exit 1
}

if command -v sha256sum >/dev/null 2>&1; then
	SHA="sha256sum"
else
	SHA="shasum -a 256"
fi

rm -rf "$OUT"
mkdir -p "$OUT"

found=0
for f in "$SRC"/*; do
	# -f, not -e: the packages/ directory must not be copied, and neither may
	# any nested tree that a future collector adds.
	[ -f "$f" ] || continue
	case "$f" in
		*.img | *.img.gz | *kernel.bin | *rootfs.tar.gz | *manifest | *buildinfo | *sha256sums | *profiles.json)
			cp -a "$f" "$OUT/"
			found=1
			;;
	esac
done

[ "$found" -eq 1 ] || {
	echo "release-assets: no firmware image in $SRC - nothing to release" >&2
	exit 1
}

# Build the checksum list outside the directory it describes, then move it in.
list=$(mktemp "${TMPDIR:-/tmp}/buddy-release-sha256.XXXXXX")
trap 'rm -f "$list"' EXIT HUP INT TERM
(
	cd "$OUT"
	find . -type f ! -name SHA256SUMS.release -print0 | sort -z | xargs -0 $SHA
) > "$list"
[ -s "$list" ] || {
	echo "release-assets: nothing to checksum" >&2
	exit 1
}
mv "$list" "$OUT/SHA256SUMS.release"
trap - EXIT HUP INT TERM

# Verify what is about to be uploaded instead of shipping a truncated copy.
if ! (
	cd "$OUT"
	$SHA -c SHA256SUMS.release >/dev/null
); then
	echo "release-assets: SHA256SUMS.release does not verify - refusing to publish" >&2
	exit 1
fi

echo "release-assets: $(wc -l < "$OUT/SHA256SUMS.release") files in $OUT"
ls -lh "$OUT"
