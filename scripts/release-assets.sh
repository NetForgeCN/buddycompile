#!/bin/sh
# Build the file set that goes to a GitHub Release.
#
# `collect-artifacts.sh` keeps bin/packages/ on purpose: an artifact that still
# carries the apk feed can be used as a package cache or mirrored as a local
# package repo. A Release is a different consumer. Uploading the same tree puts
# thousands of files and hundreds of megabytes into one release, and
# SHA256SUMS.all then lists files the downloader cannot find -- so
# `sha256sum -c` fails on every image that was downloaded correctly.
#
# This narrows the tree to what a release actually needs and recomputes the
# checksums over exactly that set, so the published list always verifies.
#
#   scripts/release-assets.sh <artifacts-dir> <out-dir>
set -eu

SRC=${1:?usage: release-assets.sh <artifacts-dir> <out-dir>}
OUT=${2:?usage: release-assets.sh <artifacts-dir> <out-dir>}
[ -d "$SRC" ] || {
	echo "release-assets: $SRC is not a directory" >&2
	exit 1
}
# The directory is wiped before use. Refuse anything that is not a real path
# distinct from the input, so a typo cannot empty the workspace.
case "$OUT" in
	/ | /*/) echo "release-assets: refusing to use '$OUT' as the output" >&2; exit 1 ;;
esac
[ ! -L "$OUT" ] || {
	echo "release-assets: refusing to use a symlink as the output" >&2
	exit 1
}
[ "$SRC" != "$OUT" ] || {
	echo "release-assets: input and output must differ" >&2
	exit 1
}

# String comparison is not enough: `artifacts/../artifacts` is a different
# string but the SAME directory, and `rm -rf "$OUT"` would destroy the input.
# Canonicalise both sides and reject an output that contains or is contained
# by the input. `pwd -P` on OUT's parent folds symlinks and `..` even when OUT
# itself does not exist yet (the usual case).
canonical() {
	case "$1" in
		/*) _p=$1 ;;
		*)  _p=$PWD/$1 ;;
	esac
	_d=$(dirname "$_p")
	_b=$(basename "$_p")
	if _c=$(cd "$_d" 2>/dev/null && pwd -P); then
		printf '%s/%s\n' "$_c" "$_b"
	else
		printf '%s\n' "$_p"
	fi
}
SRC_ABS=$(cd "$SRC" && pwd -P)
OUT_ABS=$(canonical "$OUT")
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

# Same trap as collect-artifacts.sh: build the list outside the directory it
# describes. A checksum file written in place hashes itself while still empty.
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
