#!/bin/sh
# Behavioural test: 03-config.sh must not leave a half-written .config behind.
#
# sync.sh and 04-build.sh already restore on a failed/interrupted defconfig;
# the config stage used to just `return 1`. A truncated .config is worse than
# a stale one, because the next `--stage build` reads it without complaining.
# Also proves the successful path still KEEPS defconfig's result (dependency
# `select`s) and that upstream kconfig noise stays in the log.
set -eu
KIT_DIR=$(cd "$(dirname "$0")/.." && pwd)
work=$(mktemp -d "${TMPDIR:-/tmp}/config-restore-test.XXXXXX")
trap 'rm -rf "$work"' EXIT HUP INT TERM
fail=0
ok() { echo "ok   $1"; }
bad() { echo "FAIL $1" >&2; fail=1; }

mkdir -p "$work/kit/scripts" "$work/bin" "$work/owrt"
cp "$KIT_DIR/scripts/03-config.sh" "$KIT_DIR/scripts/lib-config.sh" \
	"$KIT_DIR/scripts/lib-report.sh" "$work/kit/scripts/"

cat > "$work/bin/make" <<'FAKE'
#!/bin/sh
[ "$1" = defconfig ] || exit 0
if [ "${FAKE_FAIL:-0}" = 1 ]; then
	printf 'CONFIG_HALF=y\n' > .config
	echo "tmp/.config-package.in:1:error: something genuinely broken" >&2
	exit 2
fi
printf 'CONFIG_FROM_DEFCONFIG=y\n' > .config
echo "WARNING: Makefile 'prosody' has a dependency on 'luafilesystem5.4', which does not exist" >&2
exit 0
FAKE
chmod +x "$work/bin/make"

# --- 1. a failing defconfig restores the previous .config ------------------
printf 'CONFIG_TARGET_x86_64=y\n' > "$work/owrt/.config"
cp "$work/owrt/.config" "$work/orig.config"
rc=0
out=$(cd "$work" && PATH="$work/bin:$PATH" FAKE_FAIL=1 \
	sh "$work/kit/scripts/03-config.sh" "$work/owrt" defconfig 2>&1) || rc=$?
[ "$rc" -ne 0 ] && ok "a failing defconfig fails the stage (rc=$rc)" || \
	bad "a failing defconfig returned success"
printf '%s\n' "$out" | grep -q 'something genuinely broken' && \
	ok "the real error text is shown on the console" || \
	bad "the real error text stayed hidden"
cmp -s "$work/owrt/.config" "$work/orig.config" && \
	ok "a half-written .config was restored" || \
	bad "a half-written .config survived"

# --- 2. no .config beforehand: do not leave an empty file behind -----------
rm -f "$work/owrt/.config"
rc=0
out=$(cd "$work" && PATH="$work/bin:$PATH" FAKE_FAIL=1 \
	sh "$work/kit/scripts/03-config.sh" "$work/owrt" defconfig 2>&1) || rc=$?
[ "$rc" -ne 0 ] && [ ! -e "$work/owrt/.config" ] && \
	ok "a first-time failure removes the truncated .config instead of writing an empty one" || \
	bad "a first-time failure left a bogus .config behind"

# --- 3. the green path keeps defconfig's result and stays quiet ------------
printf 'CONFIG_TARGET_x86_64=y\n' > "$work/owrt/.config"
rc=0
out=$(cd "$work" && PATH="$work/bin:$PATH" FAKE_FAIL=0 \
	sh "$work/kit/scripts/03-config.sh" "$work/owrt" defconfig 2>&1) || rc=$?
[ "$rc" -eq 0 ] && ok "a diagnostic-only defconfig succeeds (rc=$rc)" || \
	bad "a diagnostic-only defconfig failed"
grep -qx 'CONFIG_FROM_DEFCONFIG=y' "$work/owrt/.config" && \
	ok "the successful path keeps defconfig's result" || \
	bad "the successful path restored the old config and dropped new selects"
printf '%s\n' "$out" | grep -q 'luafilesystem5.4' && \
	bad "kconfig's metadata noise leaked to the console" || \
	ok "kconfig's metadata noise stays off the console"
[ -f "$work/owrt/.buddy-defconfig.log" ] && \
	grep -q 'luafilesystem5.4' "$work/owrt/.buddy-defconfig.log" && \
	ok "the full diagnostic text is preserved in the log" || \
	bad "the diagnostics were dropped instead of logged"

[ "$fail" -eq 0 ] || { echo "test-config-restore: FAILED" >&2; exit 1; }
echo "test-config-restore: all checks passed"
