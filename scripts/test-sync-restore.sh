#!/bin/sh
# Behavioural test for scripts/sync.sh: what happens to .config when
# `make defconfig` dies halfway through rewriting it.
#
# The regression this locks down: sync.sh used to call `make -j1 defconfig`
# bare. Under `set -e` a kconfig error aborted the script right there and left
# the half-written .config on disk, so the NEXT build read a truncated config
# (04-build.sh already restored; sync.sh did not). Restoring on a signal only
# does not cover it -- defconfig fails, it is not interrupted.
#
# The other half of the contract matters too: on success the defconfig result
# is KEPT, because that is what carries dependency `select`s into .config.
# A test that only checked "old bytes come back" would pass on the very design
# lib-config.sh exists to prevent.
#
# Run: sh scripts/test-sync-restore.sh
set -eu
KIT_DIR=$(cd "$(dirname "$0")/.." && pwd)
work=$(mktemp -d "${TMPDIR:-/tmp}/sync-restore-test.XXXXXX")
trap 'rm -rf "$work"' EXIT HUP INT TERM
fail=0
ok() { echo "ok   $1"; }
bad() {
	echo "FAIL $1" >&2
	fail=1
}

# --- fake kit --------------------------------------------------------------
# Real sync.sh + lib-config.sh, stub prepare.sh (the real one rewrites an
# OpenWrt tree; irrelevant here). No .git in the fake kit, so sync.sh takes the
# "no remote" path instead of trying to pull.
mkdir -p "$work/kit/scripts" "$work/bin"
cp "$KIT_DIR/scripts/sync.sh" "$KIT_DIR/scripts/lib-config.sh" \
	"$KIT_DIR/scripts/lib-report.sh" "$work/kit/scripts/"
cat > "$work/kit/scripts/prepare.sh" <<'STUB'
#!/bin/sh
echo "prepare: stub"
STUB
chmod +x "$work/kit/scripts/prepare.sh"

# --- fake make -------------------------------------------------------------
# Clobbers .config first, exactly like a kconfig parse error after the file has
# been opened. FAKE_MAKE_RESULT=ok turns the same fake into a successful
# defconfig that legitimately rewrites the file.
cat > "$work/bin/make" <<'FAKE'
#!/bin/sh
printf 'CONFIG_FROM_DEFCONFIG=y\n' > .config
if [ "${FAKE_MAKE_RESULT:-fail}" = ok ]; then
	exit 0
fi
# Like the real thing: a quiet run says only "Error 1"; the detail needs V=s.
echo "make: *** [defconfig] Error 1" >&2
for a in "$@"; do
	[ "$a" = "V=s" ] && echo "kconfig error: unknown symbol CONFIG_FOO" >&2
done
exit 1
FAKE
chmod +x "$work/bin/make"

# --- fixture ---------------------------------------------------------------
# A minimal .config with a symbol defconfig is expected to keep.
make_tree() { # $1=dir
	mkdir -p "$1"
	printf 'CONFIG_TARGET_x86_64=y\nCONFIG_PACKAGE_luci-app-daeuniverse=y\n' > "$1/.config"
}

# --- 1. defconfig fails: previous .config comes back, exit is non-zero -----
make_tree "$work/owrt-a"
cp "$work/owrt-a/.config" "$work/orig-a.config"
rc=0
out_a=$(cd "$work" && PATH="$work/bin:$PATH" FAKE_MAKE_RESULT=fail \
	sh "$work/kit/scripts/sync.sh" "$work/owrt-a" "$work/kit" 2>&1) || rc=$?

if [ "$rc" -ne 0 ]; then
	ok "a failed defconfig fails sync.sh (rc=$rc)"
else
	bad "sync.sh returned 0 after defconfig failed"
	printf '%s\n' "$out_a" | tail -n 5 >&2
fi

if cmp -s "$work/owrt-a/.config" "$work/orig-a.config"; then
	ok "the truncated .config was replaced by the previous one"
else
	bad "the half-written .config survived defconfig failure:"
	cat "$work/owrt-a/.config" >&2
fi

if printf '%s\n' "$out_a" | grep -q '恢复 .config'; then
	ok "the restore is announced on stderr"
else
	bad "nothing said the config was being restored"
	printf '%s\n' "$out_a" | tail -n 5 >&2
fi

# The verbose retry is wrapped in `|| true` on purpose (so the restore runs).
# That is only acceptable if the failure is still reported.
if printf '%s\n' "$out_a" | grep -q 'defconfig 失败'; then
	ok "the failure is reported before the restore"
else
	bad "the defconfig failure was swallowed silently"
fi

if printf '%s\n' "$out_a" | grep -q 'kconfig error'; then
	ok "the verbose retry reached the real error (V=s)"
else
	bad "no verbose retry: the kconfig error never surfaced"
fi

# --- 2. defconfig succeeds: result is kept, not rolled back ----------------
make_tree "$work/owrt-b"
rc=0
out_b=$(cd "$work" && PATH="$work/bin:$PATH" FAKE_MAKE_RESULT=ok \
	sh "$work/kit/scripts/sync.sh" "$work/owrt-b" "$work/kit" 2>&1) || rc=$?

if [ "$rc" -eq 0 ]; then
	ok "a successful defconfig exits 0"
else
	bad "sync.sh failed on a successful defconfig (rc=$rc)"
	printf '%s\n' "$out_b" | tail -n 5 >&2
fi

if [ "$(cat "$work/owrt-b/.config" 2>/dev/null)" = "CONFIG_FROM_DEFCONFIG=y" ]; then
	ok "the defconfig result is kept (dependency selects survive)"
else
	bad "the defconfig result was rolled back: $(cat "$work/owrt-b/.config" 2>/dev/null)"
fi

if printf '%s\n' "$out_b" | grep -q '保留 defconfig 结果'; then
	ok "the config delta is reported, not applied silently"
else
	bad "the config change was silent"
	printf '%s\n' "$out_b" | tail -n 5 >&2
fi

[ "$fail" -eq 0 ] || {
	echo "test-sync-restore: FAILED" >&2
	exit 1
}
echo "test-sync-restore: all checks passed"
