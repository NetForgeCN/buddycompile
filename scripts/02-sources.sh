#!/bin/sh
# Stage 2: fetch OpenWrt source + feeds, then inject buddycompile packages.
# Run ON THE BUILD MACHINE. Idempotent: safe to re-run.
# Usage: 02-sources.sh <openwrt-dir> <kit-dir>
set -eu
OWRT_DIR=${1:?usage: 02-sources.sh <openwrt-dir> <kit-dir>}
KIT_DIR=${2:?usage: 02-sources.sh <openwrt-dir> <kit-dir>}
OWRT_DIR=$(cd "$OWRT_DIR" 2>/dev/null && pwd || echo "$OWRT_DIR")
KIT_DIR=$(cd "$KIT_DIR" && pwd)

echo "[2/4] sources: openwrt=$OWRT_DIR kit=$KIT_DIR"

# 2a. Fetch or verify the pinned OpenWrt tree. The helper is shared with CI
#     (build.yml calls the same script), so both paths compile the same commit:
#     it clones OPENWRT_TAG and then compares HEAD with OPENWRT_COMMIT from
#     pins/openwrt.mk. A tree that drifted, or a re-cut upstream release, fails
#     here instead of silently building sources nobody pinned.
sh "$KIT_DIR/scripts/openwrt-source.sh" "$OWRT_DIR"

# The tree exists now, so make the path absolute before anything else. Line 8
# can only canonicalize a path that already exists; a relative one (the README
# passes a bare `openwrt`) would stay relative and then be re-resolved from
# inside the tree by the prepare.sh calls below -- which fail, because there is
# no openwrt/openwrt.
OWRT_DIR=$(cd "$OWRT_DIR" && pwd)

cd "$OWRT_DIR"

# 2b. Feeds: local package dirs are copied directly by prepare.sh, so no
#     extra feed registration is needed. `feeds update -a` restores the
#     official v2ray-geodata, which 2c removes again.
./scripts/feeds update -a

# 2c. Inject third-party packages BEFORE feeds install (removes official geodata,
#     copies all package/ dirs into package/, seeds dl/ from vendor/).
"$KIT_DIR/scripts/prepare.sh" "$OWRT_DIR"

# 2d. Install feeds, then inject again. feeds install recreates symlinks in
#     package/feeds/, and can restore the official geodata symlink.
./scripts/feeds install -a
"$KIT_DIR/scripts/prepare.sh" "$OWRT_DIR"

echo "[2/4] done: sources + third-party packages ready"
echo "  next: run 03-config.sh to create or edit .config"
