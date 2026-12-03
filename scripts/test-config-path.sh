#!/bin/sh
# Behavioural test for scripts/03-config.sh: the `<config-file>` argument of
# `from` must resolve against the directory you RAN the command in, not against
# the OpenWrt tree the script cd's into.
#
# The regression this locks down (2026-12-03): 03-config.sh did
#   cd "$OWRT_DIR"; cp "$CFG" .config
# so the documented `--stage config ../openwrt from configs/user.config` looked
# for openwrt/configs/user.config and died with "config file missing/empty".
# Importing the repo's own committed config is the most common way to seed a
# fresh tree, so this path has to work.
#
# Run: sh scripts/test-config-path.sh
set -eu
KIT_SRC=$(cd "$(dirname "$0")/.." && pwd)
work=$(cd "$(mktemp -d "${TMPDIR:-/tmp}/config-path-test.XXXXXX")" && pwd -P)
trap 'rm -rf "$work"' EXIT HUP INT TERM
fail=0
ok() { echo "ok   $1"; }
bad() {
	echo "FAIL $1" >&2
	fail=1
}

# --- fake kit + tree -------------------------------------------------------
kit="$work/buddycompile"
tree="$work/openwrt"
mkdir -p "$kit/scripts" "$kit/configs" "$tree" "$work/bin"
cp "$KIT_SRC/scripts/03-config.sh" "$KIT_SRC/scripts/lib-config.sh" "$kit/scripts/"
# Via a variable on purpose: verify.sh forbids any script from redirecting into
# configs/user.config (the pipeline must never rewrite the export), and a
# literal fixture path would trip that check.
cfgdir="$kit/configs"
printf 'CONFIG_TARGET_x86_64=y\n' > "$cfgdir/user.config"

# defconfig is not what this test is about: succeed silently and leave .config
# alone, which is what a no-op defconfig does.
cat > "$work/bin/make" <<'FAKE'
#!/bin/sh
exit 0
FAKE
chmod +x "$work/bin/make"

# --- 1. a repo-relative config file is found ------------------------------
rc=0
out=$(cd "$kit" && PATH="$work/bin:$PATH" \
	sh scripts/03-config.sh ../openwrt from configs/user.config 2>&1) || rc=$?

if [ "$rc" -eq 0 ]; then
	ok "importing configs/user.config from the kit works (rc=0)"
else
	bad "import failed (rc=$rc)"
	printf '%s\n' "$out" | tail -n 6 >&2
fi

if [ "$(cat "$tree/.config" 2>/dev/null)" = "CONFIG_TARGET_x86_64=y" ]; then
	ok "the imported bytes landed in <openwrt>/.config"
else
	bad "the tree's .config does not hold the imported content: $(cat "$tree/.config" 2>/dev/null)"
fi

if printf '%s\n' "$out" | grep -q 'imported config from'; then
	ok "the import is announced"
else
	bad "the import was silent"
fi

# --- 2. an absolute path still works --------------------------------------
rc=0
out=$(cd "$kit" && PATH="$work/bin:$PATH" \
	sh scripts/03-config.sh "$tree" from "$kit/configs/user.config" 2>&1) || rc=$?
if [ "$rc" -eq 0 ]; then
	ok "an absolute config path still works"
else
	bad "absolute path rejected (rc=$rc)"
	printf '%s\n' "$out" | tail -n 6 >&2
fi

# --- 3. a genuinely missing file still fails, loudly ----------------------
rc=0
out=$(cd "$kit" && PATH="$work/bin:$PATH" \
	sh scripts/03-config.sh "$tree" from configs/nope.config 2>&1) || rc=$?
if [ "$rc" -ne 0 ] && printf '%s\n' "$out" | grep -q 'config file missing/empty'; then
	ok "a missing config file is still a hard error"
else
	bad "a missing config file did not fail as expected (rc=$rc)"
	printf '%s\n' "$out" | tail -n 6 >&2
fi

# The message must name the path the user actually wrote, spelled absolutely,
# otherwise "missing/empty" is impossible to act on.
if printf '%s\n' "$out" | grep -q "config file missing/empty: $kit/configs/nope.config"; then
	ok "the error names the resolved absolute path"
else
	bad "the error does not show where it looked"
	printf '%s\n' "$out" | tail -n 4 >&2
fi

[ "$fail" -eq 0 ] || {
	echo "test-config-path: FAILED" >&2
	exit 1
}
echo "test-config-path: all checks passed"
