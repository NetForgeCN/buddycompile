#!/bin/sh
# Fetch the pinned OpenWrt tree, or verify the one already on disk.
#
#   scripts/openwrt-source.sh <dest-dir>
#
# The only supported way to obtain sources: build.yml and 02-sources.sh both
# call it, so CI and the build machine compile the same commit. The tag is
# cloned (include/version.mk runs `git describe --tags`, and a release tag
# there is what makes a release image say "v25.12.6" instead of a bare sha),
# then HEAD is compared with pins/openwrt.mk. A re-tagged or force-pushed
# release fails here instead of quietly building unreviewed sources.
#
# OPENWRT_URL overrides the remote (the tests point it at a local repo).
set -eu
DEST=${1:?usage: openwrt-source.sh <dest-dir>}
KIT_DIR=$(cd "$(dirname "$0")/.." && pwd)
# shellcheck source=scripts/lib-pins.sh
. "$KIT_DIR/scripts/lib-pins.sh"
pins_load "$KIT_DIR"
URL=${OPENWRT_URL:-https://github.com/openwrt/openwrt.git}

die() {
	echo "openwrt-source: ERROR: $*" >&2
	exit 1
}

mismatch() {
	# $1 = actual commit
	cat >&2 <<EOF
openwrt-source: ERROR: source tree is not the pinned commit.
  expected: $OPENWRT_TAG -> $OPENWRT_COMMIT
  actual:   $1
Upstream re-cut the release, or the tree was checked out elsewhere. Review
what changed, then update pins/openwrt.mk. Do not build an unpinned tree.
EOF
	exit 1
}

if [ -d "$DEST/.git" ]; then
	head=$(git -C "$DEST" rev-parse HEAD 2>/dev/null || echo "")
	[ -n "$head" ] || die "$DEST is a git checkout without a readable HEAD"
	[ "$head" = "$OPENWRT_COMMIT" ] || mismatch "$head"
	echo "openwrt-source: existing tree is $OPENWRT_TAG ($head)"
	exit 0
fi

if [ -e "$DEST" ] && [ -n "$(ls -A "$DEST" 2>/dev/null || true)" ]; then
	die "$DEST exists, is not empty and is not a git checkout; move it aside first"
fi

echo "openwrt-source: cloning $OPENWRT_TAG from $URL"
git clone --depth 1 --branch "$OPENWRT_TAG" "$URL" "$DEST"
head=$(git -C "$DEST" rev-parse HEAD)
[ "$head" = "$OPENWRT_COMMIT" ] || mismatch "$head"
echo "openwrt-source: checked out $OPENWRT_TAG ($head)"
