#!/bin/sh
# Behavioural test for the host cp shim in scripts/prepare.sh.
#
# Two failures this locks down, in opposite directions:
#
#   1. A shim that could not be installed used to print "WARNING" and carry on
#      (the same swallow as the old `tools/install ... || true`). The build then
#      died an hour later with "cp: No such file or directory (os error 2)",
#      which points at a package, not at the host toolchain.
#   2. Making that a hard error must NOT break hosts that do not need the shim
#      (GNU coreutils): there, install_cp_shim is a no-op and prepare.sh has to
#      stay green even if this kit ships no host-compat/cp at all.
#
# The uutils host is simulated with a `cp` wrapper on PATH that answers
# `--version` like uutils and delegates everything else to the real cp, so the
# detection in lib-host.sh takes its real branch.
#
# Run: sh scripts/test-cp-shim.sh
set -eu
KIT_DIR=$(cd "$(dirname "$0")/.." && pwd)
work=$(mktemp -d "${TMPDIR:-/tmp}/cp-shim-test.XXXXXX")
trap 'rm -rf "$work"' EXIT HUP INT TERM
fail=0
ok() { echo "ok   $1"; }
bad() {
	echo "FAIL $1" >&2
	fail=1
}

shim_src="$KIT_DIR/scripts/host-compat/cp"
[ -x "$shim_src" ] || {
	echo "test-cp-shim: $shim_src is missing; the kit cannot ship a uutils host" >&2
	exit 1
}

# --- fake kit --------------------------------------------------------------
# prepare.sh derives KIT_DIR from its own path, and needs lib-host.sh next to
# it. `package/` and `vendor/` are absent on purpose: the package-injection and
# dl-seeding steps then skip (prepare prints a warning for vendor), leaving the
# shim step as the only thing under test.
make_kit() { # $1=dir $2=with-shim(yes|no)
	mkdir -p "$1/scripts/host-compat"
	cp "$KIT_DIR/scripts/prepare.sh" "$KIT_DIR/scripts/lib-host.sh" "$1/scripts/"
	if [ "$2" = yes ]; then
		cp "$shim_src" "$1/scripts/host-compat/cp"
	else
		rm -f "$1/scripts/host-compat/cp"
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

# --- 1. uutils host + no shim available: must fail, and say why ------------
make_kit "$work/kit-broken" no
mkdir -p "$work/owrt-1/tmp" "$work/owrt-1/staging_dir/host/bin"
rc=0
log1=$(PATH="$work/bin:$PATH" sh "$work/kit-broken/scripts/prepare.sh" "$work/owrt-1" 2>&1) || rc=$?

if [ "$rc" -ne 0 ]; then
	ok "a broken shim install fails prepare.sh (rc=$rc)"
else
	bad "prepare.sh returned 0 although the shim could not be installed"
	printf '%s\n' "$log1" | tail -n 5 >&2
fi

if printf '%s\n' "$log1" | grep -q 'prepare: ERROR: uutils cp detected'; then
	ok "the failure names the host toolchain, not a package"
else
	bad "no actionable error message"
	printf '%s\n' "$log1" | tail -n 5 >&2
fi

# --- 2. uutils host + shim available: installed, and idempotent ------------
make_kit "$work/kit-good" yes
mkdir -p "$work/owrt-2/tmp"
rc=0
log2=$(PATH="$work/bin:$PATH" sh "$work/kit-good/scripts/prepare.sh" "$work/owrt-2" 2>&1) || rc=$?

if [ "$rc" -eq 0 ]; then
	ok "prepare.sh succeeds when the shim can be installed"
else
	bad "prepare.sh failed on a working shim (rc=$rc)"
	printf '%s\n' "$log2" | tail -n 5 >&2
fi

installed="$work/owrt-2/staging_dir/host/bin/cp"
if [ -f "$installed" ] && [ ! -L "$installed" ] && cmp -s "$shim_src" "$installed"; then
	ok "the shim replaces staging_dir/host/bin/cp with a real file"
else
	bad "staging_dir/host/bin/cp is not the shim (symlink or missing)"
fi

rc=0
log2b=$(PATH="$work/bin:$PATH" sh "$work/kit-good/scripts/prepare.sh" "$work/owrt-2" 2>&1) || rc=$?
if [ "$rc" -eq 0 ] && cmp -s "$shim_src" "$installed"; then
	ok "a second run is a no-op (idempotent)"
else
	bad "the second prepare.sh run changed or dropped the shim (rc=$rc)"
fi

# --- 3. GNU host + no shim shipped: still green ----------------------------
# The real system cp answers `--version` as GNU or BSD here, so lib-host.sh
# takes the "no shim needed" branch. This is the Debian/Ubuntu <=24.04 case and
# must not be turned into a build failure by the hardening above.
if cp --version 2>/dev/null | grep -q uutils; then
	echo "skip host is uutils itself; case 3 needs a non-uutils host"
else
	mkdir -p "$work/owrt-3/tmp"
	rc=0
	log3=$(sh "$work/kit-broken/scripts/prepare.sh" "$work/owrt-3" 2>&1) || rc=$?
	if [ "$rc" -eq 0 ]; then
		ok "hosts without uutils need no shim and are not failed"
	else
		bad "prepare.sh failed on a non-uutils host (rc=$rc)"
		printf '%s\n' "$log3" | tail -n 5 >&2
	fi
fi

[ "$fail" -eq 0 ] || {
	echo "test-cp-shim: FAILED" >&2
	exit 1
}
echo "test-cp-shim: all checks passed"
