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
	echo "openwrt-source: 错误：$*" >&2
	exit 1
}

mismatch() {
	# $1 = actual commit
	cat >&2 <<EOF
openwrt-source: 错误：源码树不是 pin 的那个提交。
  期望：$OPENWRT_TAG -> $OPENWRT_COMMIT
  实际：$1
可能是上游重发了这个 tag，或者树被切换到了别处。先复核变更内容，再更新
pins/openwrt.mk。不要编译一棵没有 pin 的源码树。
EOF
	exit 1
}

if [ -d "$DEST/.git" ]; then
	head=$(git -C "$DEST" rev-parse HEAD 2>/dev/null || echo "")
	[ -n "$head" ] || die "$DEST 是 git 仓库，但读不到 HEAD"
	[ "$head" = "$OPENWRT_COMMIT" ] || mismatch "$head"
	echo "openwrt-source: 已存在的源码树就是 $OPENWRT_TAG ($head)，直接复用"
	exit 0
fi

if [ -e "$DEST" ] && [ -n "$(ls -A "$DEST" 2>/dev/null || true)" ]; then
	die "$DEST 已存在、非空、但不是 git 仓库；请先把它挪走"
fi

echo "openwrt-source: 正在克隆 ${OPENWRT_TAG}（${URL}）"
git clone --depth 1 --branch "$OPENWRT_TAG" "$URL" "$DEST"
head=$(git -C "$DEST" rev-parse HEAD)
[ "$head" = "$OPENWRT_COMMIT" ] || mismatch "$head"
echo "openwrt-source: 已检出 $OPENWRT_TAG ($head)"
