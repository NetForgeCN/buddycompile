#!/bin/sh
# Behavioural test for scripts/lib-report.sh: the three things the build
# report must get right without a real build.
#
#   1. path_rel  -- the firmware directory is shown as the operator walks it
#                   (`../openwrt/bin/targets/x86/64`), not as a machine-
#                   specific absolute path;
#   2. report_firmware -- it lists what was produced and prints the `cd` line;
#   3. report_ccache   -- it reads OpenWrt's own ccache (staging_dir/host/bin,
#                   CONFIG_CCACHE_DIR default $(TOPDIR)/.ccache) and turns
#                   ccache's English counters into one Chinese line.
#
# Run: sh scripts/test-report.sh
set -eu
KIT_DIR=$(cd "$(dirname "$0")/.." && pwd)
work=$(mktemp -d "${TMPDIR:-/tmp}/report-test.XXXXXX")
trap 'rm -rf "$work"' EXIT HUP INT TERM
fail=0
ok() { echo "ok   $1"; }
bad() {
	echo "FAIL $1" >&2
	fail=1
}

# --- 1. path_rel -----------------------------------------------------------
rel() { sh -c '. "$1/scripts/lib-report.sh"; path_rel "$2" "$3"' _ "$KIT_DIR" "$1" "$2"; }

if [ "$(rel "$work/parent/buddycompile" "$work/parent/openwrt/bin/targets/x86/64")" = \
	"../openwrt/bin/targets/x86/64" ]; then
	ok "a sibling tree renders as ../openwrt/..."
else
	bad "sibling path wrong: $(rel "$work/parent/buddycompile" "$work/parent/openwrt/bin/targets/x86/64")"
fi

if [ "$(rel "$work/a/b/buddycompile" "$work/a/openwrt")" = "../../openwrt" ]; then
	ok "a tree one level higher renders as ../../openwrt"
else
	bad "upward path wrong: $(rel "$work/a/b/buddycompile" "$work/a/openwrt")"
fi

if [ "$(rel "$work/kit" "/opt/openwrt")" = "/opt/openwrt" ]; then
	ok "no common prefix falls back to the absolute path"
else
	bad "absolute fallback wrong: $(rel "$work/kit" "/opt/openwrt")"
fi

# --- 2. duration formatting ------------------------------------------------
dur() { sh -c '. "$1/scripts/lib-report.sh"; fmt_duration "$2"' _ "$KIT_DIR" "$1"; }
if [ "$(dur 45)" = "45 秒" ] && [ "$(dur 125)" = "2 分 5 秒" ] &&
	[ "$(dur 3725)" = "1 小时 2 分 5 秒" ]; then
	ok "durations read as 秒 / 分 秒 / 小时 分 秒"
else
	bad "duration formatting wrong: $(dur 45) | $(dur 125) | $(dur 3725)"
fi

# --- 3. report_firmware ----------------------------------------------------
kit="$work/parent/buddycompile"
owrt="$work/parent/openwrt"
mkdir -p "$kit/scripts" "$owrt/bin/targets/x86/64" "$owrt/bin/targets/x86/64/nested"
cp "$KIT_DIR/scripts/lib-report.sh" "$kit/scripts/"
: > "$owrt/bin/targets/x86/64/openwrt-x86-64-generic-squashfs-combined-efi.img.gz"
: > "$owrt/bin/targets/x86/64/openwrt-x86-64-generic.manifest"

out=$(sh -c '. "$1/scripts/lib-report.sh"; report_firmware "$2" "$1"' _ "$kit" "$owrt" 2>&1)

if printf '%s\n' "$out" | grep -q '固件目录：../openwrt/bin/targets/x86/64'; then
	ok "the firmware directory is shown relative to the kit"
else
	bad "no relative firmware path"
	printf '%s\n' "$out" >&2
fi

if printf '%s\n' "$out" | grep -q 'openwrt-x86-64-generic-squashfs-combined-efi.img.gz' &&
	printf '%s\n' "$out" | grep -q 'openwrt-x86-64-generic.manifest'; then
	ok "produced images are listed"
else
	bad "the image list is empty or wrong"
	printf '%s\n' "$out" >&2
fi

if printf '%s\n' "$out" | grep -q 'cd ../openwrt/bin/targets/x86/64'; then
	ok "a copy-pasteable cd line is printed"
else
	bad "no cd line"
	printf '%s\n' "$out" >&2
fi

if printf '%s\n' "$out" | grep -q 'nested'; then
	bad "a directory was listed as an image"
else
	ok "directories are not listed as images"
fi

# --- 4. report_ccache ------------------------------------------------------
mkdir -p "$owrt/staging_dir/host/bin" "$owrt/.ccache"
printf 'CONFIG_CCACHE=y\nCONFIG_CCACHE_DIR=""\n' > "$owrt/.config"
cat > "$owrt/staging_dir/host/bin/ccache" <<'FAKE'
#!/bin/sh
# Shaped like ccache 4.x --show-stats for a cache with a 34.9% hit rate.
cat <<'STATS'
Cacheable calls:    45687 / 63831 (71.57%)
  Hits:             15925 / 45687 (34.86%)
    Direct:         11819 / 15925 (74.22%)
    Preprocessed:    4106 / 15925 (25.78%)
  Misses:           29762 / 45687 (65.14%)
Uncacheable calls:  18144 / 63831 (28.43%)
Local storage:
  Cache size (GiB):   2.3 /   5.0 (46.97%)
  Hits:             15925 / 45687 (34.86%)
STATS
FAKE
chmod +x "$owrt/staging_dir/host/bin/ccache"

out=$(sh -c '. "$1/scripts/lib-report.sh"; report_ccache "$2"' _ "$kit" "$owrt" 2>&1)

if printf '%s\n' "$out" | grep -q '命中 15925 次 / 可缓存调用 45687 次（命中率 34.9%）'; then
	ok "ccache counters are summarised as a hit rate"
else
	bad "ccache hit rate not parsed"
	printf '%s\n' "$out" >&2
fi

if printf '%s\n' "$out" | grep -q '缓存占用 2.3 / 5.0 GiB'; then
	ok "ccache size is reported"
else
	bad "ccache size not parsed"
	printf '%s\n' "$out" >&2
fi

# ccache must be read from the tree's own copy with the tree's cache dir --
# reading $HOME/.ccache would report a different build's numbers.
if printf '%s\n' "$out" | grep -q "CCACHE_DIR=$owrt/.ccache $owrt/staging_dir/host/bin/ccache"; then
	ok "the report points at the tree's own ccache and cache directory"
else
	bad "the ccache invocation is not the tree's own"
	printf '%s\n' "$out" >&2
fi

# CONFIG_CCACHE off: say so instead of printing numbers from some other cache.
printf 'CONFIG_CCACHE=n\n' > "$owrt/.config"
out=$(sh -c '. "$1/scripts/lib-report.sh"; report_ccache "$2"' _ "$kit" "$owrt" 2>&1)
if printf '%s\n' "$out" | grep -q '没开 CONFIG_CCACHE'; then
	ok "a config without ccache says so"
else
	bad "no explanation when CONFIG_CCACHE is off"
	printf '%s\n' "$out" >&2
fi

[ "$fail" -eq 0 ] || {
	echo "test-report: FAILED" >&2
	exit 1
}
echo "test-report: all checks passed"
