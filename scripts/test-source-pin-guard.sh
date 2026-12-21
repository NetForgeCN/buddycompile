#!/bin/sh
# Behavioural test for the cross-version guard in sync.sh.
#
# `git pull` updates the kit, not the existing OpenWrt source tree. Without the
# guard, running `build.sh --update` after a v25.12.6 -> v25.12.7 bump would
# rebuild the stale tree with the new pins and ship an image that still reports
# the old release. This test proves sync.sh refuses a mismatched tree BEFORE
# prepare.sh injects anything, and still accepts the pinned one.
#
# Run: sh scripts/test-source-pin-guard.sh
set -eu
KIT_SRC=$(cd "$(dirname "$0")/.." && pwd)
work=$(mktemp -d "${TMPDIR:-/tmp}/source-pin-guard.XXXXXX")
trap 'rm -rf "$work"' EXIT HUP INT TERM
fail=0
ok() { echo "ok   $1"; }
bad() {
	echo "FAIL $1" >&2
	fail=1
}

# --- fake kit: real sync.sh, stub prepare.sh, explicit pin -----------------
kit="$work/kit"
owrt="$work/openwrt"
mkdir -p "$kit/scripts" "$kit/pins" "$owrt" "$work/bin"
cp "$KIT_SRC/scripts/sync.sh" "$KIT_SRC/scripts/lib-config.sh" \
	"$KIT_SRC/scripts/lib-report.sh" "$kit/scripts/"
cat > "$kit/scripts/prepare.sh" <<'STUB'
#!/bin/sh
printf 'prepare-ran\n' >>"$TEST_LOG"
STUB
chmod +x "$kit/scripts/prepare.sh"
cat > "$work/bin/make" <<'FAKE'
#!/bin/sh
printf 'CONFIG_FROM_DEFCONFIG=y\n' >.config
exit 0
FAKE
chmod +x "$work/bin/make"

# A real git repo, so the guard has a HEAD to compare (a fake tree is skipped,
# which test-sync-restore.sh already covers).
git -C "$owrt" init -q
git -C "$owrt" -c user.name=test -c user.email=test@example.invalid \
	commit -q --allow-empty -m release
head=$(git -C "$owrt" rev-parse HEAD)
printf 'CONFIG_TARGET_x86_64=y\n' > "$owrt/.config"
write_pin() { printf 'OPENWRT_TAG:=v25.12.7\nOPENWRT_COMMIT:=%s\n' "$1" > "$kit/pins/openwrt.mk"; }

run_sync() { # $1 = log prefix
	TEST_LOG="$work/$1.prepare" PATH="$work/bin:$PATH" \
		sh "$kit/scripts/sync.sh" "$owrt" "$kit" >"$work/$1.out" 2>&1
}

# --- 1. matching pin: sync proceeds ---------------------------------------
write_pin "$head"
rc=0
run_sync match || rc=$?
if [ "$rc" -eq 0 ]; then
	ok "a tree at the pinned commit is accepted"
else
	bad "a tree at the pinned commit was refused (rc=$rc)"
	tail -n 8 "$work/match.out" >&2
fi
grep -q '源码树版本与 pin 一致' "$work/match.out" &&
	ok "the pin check is announced" || bad "the pin check was silent"
[ -f "$work/match.prepare" ] && ok "prepare.sh still runs" ||
	bad "prepare.sh did not run for a matching tree"

# --- 2. mismatched pin: hard fail BEFORE prepare --------------------------
printf 'CONFIG_TARGET_x86_64=y\n' > "$owrt/.config"
write_pin 0000000000000000000000000000000000000000
rc=0
run_sync mismatch || rc=$?
if [ "$rc" -ne 0 ]; then
	ok "a stale tree is refused (rc=$rc)"
else
	bad "a stale tree was silently accepted"
fi
grep -q '不一致' "$work/mismatch.out" &&
	ok "the refusal explains the mismatch" || {
		bad "no explanation for the mismatch"
		tail -n 8 "$work/mismatch.out" >&2
	}
grep -q -- '--stage sources' "$work/mismatch.out" &&
	ok "the refusal points at the upgrade path" ||
	bad "the refusal gives no upgrade command"
[ ! -f "$work/mismatch.prepare" ] && ok "nothing was injected into the stale tree" ||
	bad "prepare.sh ran despite the version mismatch"
[ "$(cat "$owrt/.config")" = 'CONFIG_TARGET_x86_64=y' ] &&
	ok ".config was left untouched" || bad ".config was modified on refusal"

[ "$fail" -eq 0 ] || { echo "test-source-pin-guard: FAILED" >&2; exit 1; }
echo "test-source-pin-guard: all checks passed"
