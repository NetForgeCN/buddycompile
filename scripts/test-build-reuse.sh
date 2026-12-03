#!/bin/sh
# Behavioural test for the sync -> build hand-off (--synced).
#
# `sh scripts/build.sh --update` used to run the whole "inject packages +
# normalise .config" pair twice: once in sync.sh, once at the top of
# 04-build.sh. The second run was not merely slow -- prepare.sh purges
# tmp/info, so the second defconfig re-parsed the entire package tree
# (~30 s on the build machine) to produce a byte-identical .config.
#
# This test pins both halves of the contract:
#   1. `--synced` really skips prepare.sh and defconfig;
#   2. the default (standalone `--stage build` / `--build`) still runs them --
#      that entry point has no sync in front of it and would otherwise build a
#      tree with stale menus;
#   3. update-build.sh is the one place that passes the flag.
#
# Run: sh scripts/test-build-reuse.sh
set -eu
KIT_DIR=$(cd "$(dirname "$0")/.." && pwd)
work=$(mktemp -d "${TMPDIR:-/tmp}/build-reuse-test.XXXXXX")
trap 'rm -rf "$work"' EXIT HUP INT TERM
fail=0
ok() { echo "ok   $1"; }
bad() {
	echo "FAIL $1" >&2
	fail=1
}

# A fake kit with the real stage-4 script and its libraries, but a prepare.sh
# that only records that it ran: the real one copies packages and touches dl/.
kit="$work/parent/buddycompile"
owrt="$work/parent/openwrt"
mkdir -p "$kit/scripts" "$owrt/target/linux/x86" "$work/bin"
cp "$KIT_DIR/scripts/04-build.sh" "$KIT_DIR/scripts/kernel-config.sh" \
	"$KIT_DIR/scripts/lib-host.sh" "$KIT_DIR/scripts/lib-config.sh" \
	"$KIT_DIR/scripts/lib-report.sh" "$KIT_DIR/scripts/lib-repro.sh" \
	"$kit/scripts/"
cat >"$kit/scripts/prepare.sh" <<'EOS'
#!/bin/sh
printf 'PREPARE-RAN\n' >>"$TEST_LOG"
EOS
chmod +x "$kit/scripts/prepare.sh"

# Stub make: every invocation is recorded, so the presence or absence of a
# `defconfig` call is directly observable.
cat >"$work/bin/make" <<'EOS'
#!/bin/sh
printf 'MAKE %s\n' "$*" >>"$TEST_LOG"
exit 0
EOS
chmod +x "$work/bin/make"

printf '# CONFIG_X86_SGX is not set\n' >"$owrt/target/linux/x86/config-6.12"
printf 'CONFIG_TARGET_x86_64=y\n' >"$owrt/.config"

run_build() {
	# run_build <log> [extra args...]
	_log=$1
	shift
	TEST_LOG=$_log PATH="$work/bin:$PATH" \
		sh "$kit/scripts/04-build.sh" "$owrt" 2 "$@" >"$_log.out" 2>&1 || {
		echo "04-build.sh failed:" >&2
		cat "$_log.out" >&2
		return 1
	}
}

# --- 1. --synced skips the pair -------------------------------------------
if run_build "$work/synced.log" --synced; then
	if grep -q 'PREPARE-RAN' "$work/synced.log"; then
		bad "--synced still ran prepare.sh"
	elif grep -q 'MAKE -j1 defconfig' "$work/synced.log"; then
		bad "--synced still ran defconfig"
	elif grep -q '跳过重复的注入与 defconfig' "$work/synced.log.out"; then
		ok "--synced skips prepare.sh and defconfig, and says so"
	else
		bad "--synced skipped them but printed no explanation"
	fi
fi

# --- 2. standalone build still does both ----------------------------------
printf 'CONFIG_TARGET_x86_64=y\n' >"$owrt/.config"
if run_build "$work/standalone.log"; then
	if grep -q 'PREPARE-RAN' "$work/standalone.log"; then
		ok "a standalone build still injects the packages"
	else
		bad "standalone build skipped prepare.sh (stale tree would be built)"
	fi
	if grep -q 'MAKE -j1 defconfig' "$work/standalone.log"; then
		ok "a standalone build still normalises .config"
	else
		bad "standalone build skipped defconfig"
	fi
fi

# --- 3. only update-build.sh passes the flag ------------------------------
if grep -q -- '--synced' "$KIT_DIR/scripts/update-build.sh"; then
	ok "update-build.sh hands the sync result to stage 4"
else
	bad "update-build.sh does not pass --synced (duplicate prepare+defconfig)"
fi

# The other entry points must NOT pass it: build.sh's --build / --stage build
# call 04-build.sh directly, with no sync in front.
if grep -q -- '--synced' "$KIT_DIR/scripts/build.sh"; then
	bad "build.sh passes --synced although it never runs sync.sh"
else
	ok "build.sh leaves the standalone path standalone"
fi

# --- 4. an unknown third argument is refused, not ignored -----------------
if TEST_LOG="$work/bogus.log" PATH="$work/bin:$PATH" \
	sh "$kit/scripts/04-build.sh" "$owrt" 2 --syncedd >"$work/bogus.out" 2>&1; then
	bad "a misspelled --syncedd was accepted silently"
elif grep -q '只支持 --synced' "$work/bogus.out"; then
	ok "a misspelled flag is refused with a Chinese usage line"
else
	bad "misspelled flag failed without explaining why"
fi

[ "$fail" -eq 0 ] || exit 1
echo "all build-reuse checks passed"
