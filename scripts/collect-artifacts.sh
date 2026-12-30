#!/bin/sh
# Collect the firmware artifacts from an OpenWrt build tree and write checksums.
#
#   scripts/collect-artifacts.sh <openwrt-dir> <out-dir>
#
# The checksum list SHA256SUMS.all is built outside the scanned directory (so
# it cannot hash itself) and named to avoid colliding with OpenWrt's own
# lowercase `sha256sums` on case-insensitive filesystems.
set -eu
OWRT_DIR=${1:?usage: collect-artifacts.sh <openwrt-dir> <out-dir>}
OUT_DIR=${2:?usage: collect-artifacts.sh <openwrt-dir> <out-dir>}
[ -d "$OWRT_DIR/bin" ] || {
	echo "collect: $OWRT_DIR/bin 不存在 —— 没有编译产物可收集" >&2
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
	echo "collect: $OWRT_DIR/bin/targets/x86/64 里没有找到固件镜像" >&2
	exit 1
}

# Build the list outside the directory, then move it in.
list=$(mktemp "${TMPDIR:-/tmp}/buddy-sha256sums.XXXXXX")
trap 'rm -f "$list"' EXIT HUP INT TERM
(
	cd "$OUT_DIR"
	find . -type f ! -name SHA256SUMS.all -print0 | sort -z | xargs -0 $SHA
) > "$list"
if [ ! -s "$list" ]; then
	echo "collect: 没有文件可以计算校验和" >&2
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
	echo "collect: SHA256SUMS.all 自校验失败 —— 拒绝发布" >&2
	exit 1
fi

echo "collect: 已收集 $(wc -l < "$OUT_DIR/SHA256SUMS.all") 个文件到 $OUT_DIR"
ls -lh "$OUT_DIR"
