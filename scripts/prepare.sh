#!/bin/sh
# Inject buddycompile packages into an OpenWrt source tree and replace the
# official v2ray-geodata package. Idempotent; safe to run after every
# `./scripts/feeds update -a` (which restores the official package).
set -eu

KIT_DIR=$(cd "$(dirname "$0")/.." && pwd)
OWRT_DIR=${1:-$PWD}
OWRT_DIR=$(cd "$OWRT_DIR" && pwd)

# shellcheck source=scripts/lib-host.sh
. "$KIT_DIR/scripts/lib-host.sh"

echo "prepare（注入）：本库=$KIT_DIR 源码树=$OWRT_DIR"

# 1. Replace the official geodata package and its feed symlink.
rm -rf "$OWRT_DIR/feeds/packages/net/v2ray-geodata"
rm -f "$OWRT_DIR/package/feeds/packages/v2ray-geodata"

# 2. Install this kit's package directories. A group may hold several package
#    Makefiles (e.g. luci-app-lucky/lucky, daeuniverse/{dae,honk,i18n,...});
#    copy the whole group so OpenWrt's scan sees every sub-package.
for group in "$KIT_DIR"/package/*; do
	[ -d "$group" ] || continue
	name=$(basename "$group")
	if [ "$name" = net ]; then
		mkdir -p "$OWRT_DIR/package/net"
		rm -rf "$OWRT_DIR/package/net/v2ray-geodata"
		cp -a "$group/v2ray-geodata" "$OWRT_DIR/package/net/"
	else
		rm -rf "$OWRT_DIR/package/$name"
		cp -a "$group" "$OWRT_DIR/package/$name"
	fi
done

# 3. Seed OpenWrt's dl/ from pinned upstream apks (local vendor/ cache).
#     OpenWrt include/download.mk accepts a file in dl/ whose sha256 matches
#     PKG_HASH with no network access. fetch-vendor.sh populates the gitignored
#     cache from the immutable release URL + SHA-256 in pins/*.mk, never `latest`.
#     The guard keeps minimal fixture kits (e.g. test-host-cp.sh) working.
if [ -f "$KIT_DIR/scripts/fetch-vendor.sh" ] && [ -f "$KIT_DIR/pins/daeuniverse.mk" ]; then
	sh "$KIT_DIR/scripts/fetch-vendor.sh"
fi
for group in daeuniverse airplay2; do
	mkdir -p "$OWRT_DIR/dl"
	for src in "$KIT_DIR"/vendor/$group/*; do
		[ -f "$src" ] || continue
		dst="$OWRT_DIR/dl/$(basename "$src")"
		if [ ! -f "$dst" ] || ! cmp -s "$src" "$dst"; then
			cp -f "$src" "$dst"
			echo "prepare（注入）：vendor 包 $(basename "$src") -> dl/"
		fi
	done
done

# 4. Purge OpenWrt package metadata caches so menuconfig reflects the current
#    package set: tmp/info/, tmp/.packageinfo, tmp/.packagedeps,
#    tmp/.config-package.in, tmp/.config-feeds.in and feeds/*.tmp/info/.
rm -rf "$OWRT_DIR/tmp/info"
rm -f "$OWRT_DIR/tmp/.packageinfo" "$OWRT_DIR/tmp/.packagedeps" \
	"$OWRT_DIR/tmp/.config-package.in" "$OWRT_DIR/tmp/.config-feeds.in"
for d in "$OWRT_DIR"/feeds/*.tmp/info; do
	[ -d "$d" ] && rm -rf "$d"
done
find "$OWRT_DIR/tmp" -name '*.tmp' -delete 2>/dev/null || true

# 5. Install the host cp adapter for uutils hosts. 04-build.sh re-applies it
#    after `make tools/install`, which restores the system symlink.
install_host_cp "$OWRT_DIR" || {
	echo "prepare（注入）：错误：宿主 cp 适配器安装失败：$OWRT_DIR/staging_dir/host/bin" >&2
	echo "prepare（注入）：带绝对软链的包（如 oxidns-core）会编译失败，请先修复宿主工具链" >&2
	exit 1
}

echo "prepare（注入）：完成"
