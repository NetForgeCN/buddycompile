#!/bin/sh
# Behavioural test for the host cp adapter installed by prepare.sh.
#
# Tests two invariants:
#   1. On a uutils host, a missing adapter is a hard error naming the host
#      toolchain, not a delayed package-install failure.
#   2. On a GNU/BSD host, prepare.sh is a no-op for the adapter and stays green
#      even when scripts/host-tools/cp is absent.
#
# The uutils host is simulated with a `cp` wrapper on PATH that answers
# `--version` like uutils and delegates everything else to the real cp.
#
# Run: sh scripts/test-host-cp.sh
set -eu
KIT_DIR=$(cd "$(dirname "$0")/.." && pwd)
work=$(mktemp -d "${TMPDIR:-/tmp}/host-cp-test.XXXXXX")
trap 'rm -rf "$work"' EXIT HUP INT TERM
fail=0
ok() { echo "ok   $1"; }
bad() {
	echo "FAIL $1" >&2
	fail=1
}

adapter_src="$KIT_DIR/scripts/host-tools/cp"
[ -x "$adapter_src" ] || {
	echo "test-host-cp: $adapter_src is missing; the kit cannot support a uutils host" >&2
	exit 1
}

# --- fake kit --------------------------------------------------------------
# prepare.sh derives KIT_DIR from its own path and needs lib-host.sh next to
# it. package/ and vendor/ are deliberately absent to isolate step 5.
make_kit() { # $1=dir $2=with-adapter(yes|no)
	mkdir -p "$1/scripts/host-tools"
	cp "$KIT_DIR/scripts/prepare.sh" "$KIT_DIR/scripts/lib-host.sh" "$1/scripts/"
	if [ "$2" = yes ]; then
		cp "$adapter_src" "$1/scripts/host-tools/cp"
	else
		rm -f "$1/scripts/host-tools/cp"
	fi
}

# --- fake uutils cp --------------------------------------------------------
mkdir -p "$work/bin"
cat > "$work/bin/cp" <<'FAKE'
#!/bin/sh
if [ "${1:-}" = "--version" ]; then
	echo "cp (uutils coreutils) 0.0.30"
	exit 0
fi
exec /bin/cp "$@"
FAKE
chmod +x "$work/bin/cp"

# --- 1. uutils host + adapter missing: hard error --------------------------
make_kit "$work/kit-broken" no
mkdir -p "$work/owrt-1/tmp" "$work/owrt-1/staging_dir/host/bin"
rc=0
log1=$(PATH="$work/bin:$PATH" sh "$work/kit-broken/scripts/prepare.sh" "$work/owrt-1" 2>&1) || rc=$?

if [ "$rc" -ne 0 ]; then
	ok "a missing adapter fails prepare.sh (rc=$rc)"
else
	bad "prepare.sh returned 0 although the adapter could not be installed"
	printf '%s\n' "$log1" | tail -n 5 >&2
fi

if printf '%s\n' "$log1" | grep -q 'prepare（注入）：错误：宿主 cp 适配器安装失败'; then
	ok "the failure names the host toolchain, not a package"
else
	bad "no actionable error message"
	printf '%s\n' "$log1" | tail -n 5 >&2
fi

# --- 2. uutils host + adapter present: installed, idempotent ---------------
make_kit "$work/kit-good" yes
mkdir -p "$work/owrt-2/tmp"
rc=0
log2=$(PATH="$work/bin:$PATH" sh "$work/kit-good/scripts/prepare.sh" "$work/owrt-2" 2>&1) || rc=$?

if [ "$rc" -eq 0 ]; then
	ok "prepare.sh succeeds when the adapter is installed"
else
	bad "prepare.sh failed on a working adapter (rc=$rc)"
	printf '%s\n' "$log2" | tail -n 5 >&2
fi

installed="$work/owrt-2/staging_dir/host/bin/cp"
if [ -f "$installed" ] && [ ! -L "$installed" ] && cmp -s "$adapter_src" "$installed"; then
	ok "the adapter replaces staging_dir/host/bin/cp with a real file"
else
	bad "staging_dir/host/bin/cp is not the adapter (symlink or missing)"
fi

rc=0
log2b=$(PATH="$work/bin:$PATH" sh "$work/kit-good/scripts/prepare.sh" "$work/owrt-2" 2>&1) || rc=$?
if [ "$rc" -eq 0 ] && cmp -s "$adapter_src" "$installed"; then
	ok "a second run is a no-op (idempotent)"
else
	bad "the second prepare.sh run changed or dropped the adapter (rc=$rc)"
fi

# --- 3. GNU/BSD host + no adapter: still green -----------------------------
if cp --version 2>/dev/null | grep -q uutils; then
	echo "skip host is uutils itself; case 3 needs a non-uutils host"
else
	mkdir -p "$work/owrt-3/tmp"
	rc=0
	log3=$(sh "$work/kit-broken/scripts/prepare.sh" "$work/owrt-3" 2>&1) || rc=$?
	if [ "$rc" -eq 0 ]; then
		ok "hosts without uutils need no adapter and are not failed"
	else
		bad "prepare.sh failed on a non-uutils host (rc=$rc)"
		printf '%s\n' "$log3" | tail -n 5 >&2
	fi
fi

[ "$fail" -eq 0 ] || {
	echo "test-host-cp: FAILED" >&2
	exit 1
}
echo "test-host-cp: all checks passed"
