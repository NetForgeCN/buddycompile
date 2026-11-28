#!/bin/sh
# Inject buddycompile packages into an OpenWrt source tree and remove the
# official v2ray-geodata package. Safe to run repeatedly, including after
# every `./scripts/feeds update -a` (which restores the official package).
set -eu

KIT_DIR=$(cd "$(dirname "$0")/.." && pwd)
OWRT_DIR=${1:-$PWD}
OWRT_DIR=$(cd "$OWRT_DIR" && pwd)

echo "prepare: kit=$KIT_DIR openwrt=$OWRT_DIR"

# 1. Remove the official geodata package and any feed symlink to it.
rm -rf "$OWRT_DIR/feeds/packages/net/v2ray-geodata"
rm -f "$OWRT_DIR/package/feeds/packages/v2ray-geodata"

# 2. Install this kit's package directories.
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

# 3. Optional kernel options for dae/honk. Idempotent.
KC="$OWRT_DIR/target/linux/x86/64/config-default"
[ -f "$KC" ] || KC="$OWRT_DIR/target/linux/x86/64/config-6.12"
if [ -f "$KC" ] && ! grep -q '^CONFIG_CGROUP_BPF=y' "$KC"; then
	cat "$KIT_DIR/configs/kernel-dae.fragment" >> "$KC"
	echo "prepare: appended kernel fragment to $KC"
fi

# 4. Drop stale OpenWrt package metadata, otherwise removed packages linger.
#    tmp/info/ holds one .packageinfo-<pkg> cache PER PACKAGE; if we only
#    remove the aggregated tmp/.packageinfo, make defconfig re-merges the old
#    per-package cache and menu changes (e.g. CATEGORY) never take effect.
rm -rf "$OWRT_DIR/tmp/info"
rm -f "$OWRT_DIR/tmp/.packageinfo" "$OWRT_DIR/tmp/.packagedeps" \
	"$OWRT_DIR/tmp/.config-package.in" "$OWRT_DIR/tmp/.config-feeds.in"
for f in "$OWRT_DIR"/feeds/*.tmp/.packageinfo; do
	[ -f "$f" ] && rm -f "$f"
done

echo "prepare: done"
