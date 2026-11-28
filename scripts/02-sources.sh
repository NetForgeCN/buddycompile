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

# 2a. Clone the pinned OpenWrt branch if not present.
if [ ! -d "$OWRT_DIR/.git" ]; then
	git clone --depth 1 --branch v25.12.6 https://github.com/openwrt/openwrt.git "$OWRT_DIR"
else
	echo "  openwrt tree exists, skipping clone"
fi

cd "$OWRT_DIR"

# 2b. Feeds: make sure the kit's own feed is registered, then update.
FEEDS_CONF=feeds.conf
if ! grep -q 'buddycompile' "$FEEDS_CONF" 2>/dev/null; then
	# Local package dirs are injected directly by prepare.sh; no extra feed needed.
	:
fi
./scripts/feeds update -a

# 2c. Inject third-party packages BEFORE feeds install (removes official geodata,
#     copies all package/ dirs, appends kernel fragment).
"$KIT_DIR/scripts/prepare.sh" "$OWRT_DIR"

# 2d. Install feeds, then inject again (feeds install can recreate symlinks).
./scripts/feeds install -a
"$KIT_DIR/scripts/prepare.sh" "$OWRT_DIR"

echo "[2/4] done: sources + third-party packages ready"
echo "  next: run 03-config.sh to create or edit .config"
