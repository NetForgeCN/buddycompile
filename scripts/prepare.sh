#!/bin/sh
# Inject buddycompile packages into an OpenWrt source tree and remove the
# official v2ray-geodata package. Safe to run repeatedly, including after
# every `./scripts/feeds update -a` (which restores the official package).
#
# Paths and cache locations below were verified against a real OpenWrt
# v25.12.6 x86/64 tree on the build machine (2026-11-28). Do not replace
# them with guesses.
set -eu

KIT_DIR=$(cd "$(dirname "$0")/.." && pwd)
OWRT_DIR=${1:-$PWD}
OWRT_DIR=$(cd "$OWRT_DIR" && pwd)

# shellcheck source=scripts/lib-host.sh
. "$KIT_DIR/scripts/lib-host.sh"

echo "prepare（注入）：本库=$KIT_DIR 源码树=$OWRT_DIR"

# 1. Remove the official geodata package and any feed symlink to it.
#    `feeds update -a` recreates feeds/packages/net/v2ray-geodata;
#    `feeds install -a` recreates package/feeds/packages/v2ray-geodata.
rm -rf "$OWRT_DIR/feeds/packages/net/v2ray-geodata"
rm -f "$OWRT_DIR/package/feeds/packages/v2ray-geodata"

# 2. Remove package dirs this kit USED to inject but no longer ships.
#    Without this, a renamed package leaves a stale copy in the OpenWrt tree
#    that reintroduces the exact scan collision we fixed (e.g. old `lucky/`
#    next to new `luci-app-lucky/`). Keep this list explicit: never blindly
#    delete package/ dirs we do not own.
for old in lucky pulse openappfilter; do
	if [ ! -e "$KIT_DIR/package/$old" ] && [ -e "$OWRT_DIR/package/$old" ]; then
		rm -rf "$OWRT_DIR/package/$old"
		echo "prepare（注入）：清理旧版本残留的包 $old"
	fi
done

# 3. Install this kit's package directories.
#    A top-level group may itself contain several package Makefiles
#    (e.g. luci-app-lucky/lucky, daeuniverse/{dae,honk,i18n,...}).
#    Copy the whole group so OpenWrt's scan sees every sub-package.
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

# 3b. Seed OpenWrt's dl/ from vendored binaries so builds are fully offline.
#    Verified behaviour (OpenWrt include/download.mk): a file already in
#    dl/ whose sha256 matches PKG_HASH is accepted without any network access.
#    The apks come from this repo's immutable vendor/ dir, NOT from the mutable
#    upstream release -- this is what makes rebuilds immune to upstream
#    re-uploading same-named assets. Both vendor groups use the same flow.
for group in daeuniverse airplay2; do
	if [ -d "$KIT_DIR/vendor/$group" ]; then
		mkdir -p "$OWRT_DIR/dl"
		for src in "$KIT_DIR"/vendor/$group/*; do
			[ -f "$src" ] || continue
			dst="$OWRT_DIR/dl/$(basename "$src")"
			# Only copy if missing or byte-different, to avoid clobbering a good file.
			if [ ! -f "$dst" ] || ! cmp -s "$src" "$dst"; then
				cp -f "$src" "$dst"
				echo "prepare（注入）：vendor 包 $(basename "$src") -> dl/"
			fi
		done
	else
		echo "prepare（注入）：警告：缺少 ${KIT_DIR}/vendor/${group}，${group} 无法离线构建" >&2
	fi
done

# 4. Drop stale OpenWrt package metadata; otherwise removed packages and old
#    CATEGORY/SUBMENU values linger in menuconfig. Verified locations on
#    OpenWrt v25.12.6 x86/64:
#      - tmp/info/                    one .packageinfo-<pkg> cache PER PACKAGE
#      - tmp/.packageinfo             aggregated cache
#      - feeds/<name>.tmp/info/       per-feed package cache
#    (There is no feeds/*.tmp/.packageinfo file -- that was an earlier guess.)
rm -rf "$OWRT_DIR/tmp/info"
rm -f "$OWRT_DIR/tmp/.packageinfo" "$OWRT_DIR/tmp/.packagedeps" \
	"$OWRT_DIR/tmp/.config-package.in" "$OWRT_DIR/tmp/.config-feeds.in"
for d in "$OWRT_DIR"/feeds/*.tmp/info; do
	[ -d "$d" ] && rm -rf "$d"
done
# Leftover *.tmp files from an interrupted parallel scan can collide with a
# fresh scan: two writers both create $$@.tmp, one `mv`s it, the other's `mv`
# fails with "No such file or directory" (observed when update-build ran
# right after prepare on 2026-11-28). Purge them so the next scan starts clean.
find "$OWRT_DIR/tmp" -name '*.tmp' -delete 2>/dev/null || true

# 5. Host CP shim for uutils coreutils (Ubuntu 25.10+/Fedora 42+).
#    See scripts/lib-host.sh for why the shim replaces staging_dir/host/bin/cp
#    instead of merely sitting on our own PATH. 04-build.sh re-runs the
#    installer after `make tools/install`, which restores the system symlink.
#
#    This used to print a warning and carry on -- the same swallow as the old
#    `tools/install ... || true`. It is not cosmetic: without the shim the
#    first package shipping an absolute symlink dies with
#    "cp: No such file or directory (os error 2)", a message that points at
#    the package, not at the host toolchain, and only after the build has
#    spent an hour getting there. Fail here instead.
install_cp_shim "$OWRT_DIR" || {
	echo "prepare（注入）：错误：检测到 uutils cp，但垫片装不进 $OWRT_DIR/staging_dir/host/bin" >&2
	echo "prepare（注入）：带绝对软链的包（如 oxidns-core）一定会编译失败，先修好宿主 cp 再跑" >&2
	exit 1
}

echo "prepare（注入）：完成"
