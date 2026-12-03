#!/bin/sh
# Behavioural test: kconfig's package-metadata diagnostics are logged, not
# printed, and never read as a build failure.
#
# The regression this locks down: 04-build.sh ran `make -j1 defconfig` with only
# stdout redirected, so kconfig's stderr went straight to the console -- in the
# middle of a healthy build:
#
#   WARNING: Makefile 'package/feeds/packages/prosody/Makefile' has a
#            dependency on 'luafilesystem5.4', which does not exist
#   tmp/.config-package.in:65977:error: recursive dependency detected!
#   ...
#
# Measured on v25.12.6 (2026-12-03): `make defconfig` exits 0 and .config stays
# byte-identical, because the symbols involved are all unset. The text is real
# but inert -- and it belongs to upstream feeds, not to this build. So it is
# written to .buddy-defconfig.log and NOT reported on the console at all: an
# earlier revision printed a one-line summary, which still put the word
# "error" in front of the operator for something that cannot fail.
#
# Run: sh scripts/test-defconfig-noise.sh
set -eu
KIT_DIR=$(cd "$(dirname "$0")/.." && pwd)
work=$(mktemp -d "${TMPDIR:-/tmp}/defconfig-noise-test.XXXXXX")
trap 'rm -rf "$work"' EXIT HUP INT TERM
fail=0
ok() { echo "ok   $1"; }
bad() {
	echo "FAIL $1" >&2
	fail=1
}

# --- fake kit --------------------------------------------------------------
mkdir -p "$work/kit/scripts" "$work/bin"
cp "$KIT_DIR/scripts/sync.sh" "$KIT_DIR/scripts/lib-config.sh" \
	"$KIT_DIR/scripts/lib-report.sh" "$work/kit/scripts/"
cat > "$work/kit/scripts/prepare.sh" <<'STUB'
#!/bin/sh
echo "prepare: stub"
STUB
chmod +x "$work/kit/scripts/prepare.sh"

# --- fake make -------------------------------------------------------------
# Succeeds, but reproduces both diagnostics on stderr exactly as kconfig does.
cat > "$work/bin/make" <<'FAKE'
#!/bin/sh
printf 'CONFIG_FROM_DEFCONFIG=y\n' > .config
cat >&2 <<'NOISE'
WARNING: Makefile 'package/feeds/packages/prosody/Makefile' has a dependency on 'luafilesystem5.4', which does not exist
tmp/.config-package.in:65977:error: recursive dependency detected!
tmp/.config-package.in:65977:	symbol PACKAGE_luci-app-weechat depends on PACKAGE_weechat-full
tmp/.config-package.in:106905:	symbol PACKAGE_weechat-full depends on PACKAGE_weechat-minimal
tmp/.config-package.in:106936:	symbol PACKAGE_weechat-minimal is selected by PACKAGE_luci-app-weechat
For a resolution refer to Documentation/kbuild/kconfig-language.rst
NOISE
exit 0
FAKE
chmod +x "$work/bin/make"

mkdir -p "$work/owrt"
printf 'CONFIG_TARGET_x86_64=y\n' > "$work/owrt/.config"

rc=0
out=$(cd "$work" && PATH="$work/bin:$PATH" \
	sh "$work/kit/scripts/sync.sh" "$work/owrt" "$work/kit" 2>&1) || rc=$?

if [ "$rc" -eq 0 ]; then
	ok "a defconfig that only warns still succeeds (rc=$rc)"
else
	bad "sync.sh failed on diagnostic-only output (rc=$rc)"
	printf '%s\n' "$out" | tail -n 8 >&2
fi

# The whole point: the word "error" must not reach the console on a green run.
if printf '%s\n' "$out" | grep -q 'recursive dependency detected'; then
	bad "kconfig's recursive-dependency text leaked to the console"
	printf '%s\n' "$out" | grep 'recursive dependency' >&2
else
	ok "the recursive-dependency text stays out of the console"
fi

if printf '%s\n' "$out" | grep -q 'WARNING: Makefile'; then
	bad "kconfig's missing-dependency warnings leaked to the console"
else
	ok "the metadata warnings stay out of the console"
fi

# Not even a summary: it is upstream metadata with no bearing on this image.
if printf '%s\n' "$out" | grep -q 'kconfig'; then
	bad "the console still mentions kconfig's metadata diagnostics"
	printf '%s\n' "$out" | grep 'kconfig' >&2
else
	ok "the console says nothing about the suppressed diagnostics"
fi

log="$work/owrt/.buddy-defconfig.log"
if [ -f "$log" ] && grep -q 'luafilesystem5.4' "$log" &&
	grep -q 'recursive dependency' "$log"; then
	ok "the full text is preserved in the log"
else
	bad "the diagnostics were dropped instead of logged"
	cat "$log" 2>/dev/null >&2
fi

# --- the log must not become a hiding place for real failures ---------------
# Same fake, non-zero exit: the caller has to see the text and fail.
cat > "$work/bin/make" <<'FAKE'
#!/bin/sh
printf 'CONFIG_HALF=y\n' > .config
echo "tmp/.config-package.in:1:error: something genuinely broken" >&2
exit 2
FAKE
chmod +x "$work/bin/make"
printf 'CONFIG_TARGET_x86_64=y\n' > "$work/owrt/.config"
cp "$work/owrt/.config" "$work/orig.config"

rc=0
out=$(cd "$work" && PATH="$work/bin:$PATH" \
	sh "$work/kit/scripts/sync.sh" "$work/owrt" "$work/kit" 2>&1) || rc=$?

if [ "$rc" -ne 0 ]; then
	ok "a genuinely failing defconfig still fails (rc=$rc)"
else
	bad "sync.sh returned 0 on a failing defconfig"
fi

if printf '%s\n' "$out" | grep -q 'something genuinely broken'; then
	ok "the failure text is shown, not just logged"
else
	bad "the real error stayed hidden in the log"
	printf '%s\n' "$out" | tail -n 8 >&2
fi

if cmp -s "$work/owrt/.config" "$work/orig.config"; then
	ok "the half-written .config was restored"
else
	bad "the half-written .config survived"
fi

[ "$fail" -eq 0 ] || {
	echo "test-defconfig-noise: FAILED" >&2
	exit 1
}
echo "test-defconfig-noise: all checks passed"
