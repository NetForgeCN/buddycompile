#!/bin/sh
# Behavioural test for scripts/release-packages.sh with a fake `gh` on PATH.
# Proves:
#   1. a new release is created with all apks + the checksum list;
#   2. an existing release is updated with --clobber AND stale assets are
#      deleted (otherwise SHA256SUMS.buddy would list a file that is not there);
#   3. an invalid tag is refused before any gh call;
#   4. a locally failing checksum refuses publication entirely.
#
# Run: sh scripts/test-release-packages.sh
set -eu
KIT_DIR=$(cd "$(dirname "$0")/.." && pwd)
work=$(mktemp -d "${TMPDIR:-/tmp}/release-pkg-test.XXXXXX")
trap 'rm -rf "$work"' EXIT HUP INT TERM
fail=0
ok() { echo "ok   $1"; }
bad() {
	echo "FAIL $1" >&2
	fail=1
}

bin="$work/bin"
mkdir -p "$bin" "$work/group"
cat > "$bin/gh" <<'EOF'
#!/bin/sh
# Fake gh: record every invocation, and report an existing release only when
# the marker file is present.
echo "$*" >> "$GH_LOG"
case "$1 $2" in
	"release view")
		[ -f "$GH_EXISTING" ] && exit 0 || exit 1
		;;
esac
exit 0
EOF
chmod +x "$bin/gh"

apk="$work/group/luci-app-demo-1.0.0-r1.apk"
echo "demo apk" > "$apk"
(cd "$work/group" && sha256sum ./*.apk > SHA256SUMS.buddy)

run() {
	GH_TOKEN=fake PATH="$bin:$PATH" GH_LOG="$work/gh.log" GH_EXISTING="$work/existing" \
		sh "$KIT_DIR/scripts/release-packages.sh" "$@"
}

# --- 1. new release -------------------------------------------------------
: > "$work/gh.log"
rm -f "$work/existing"
if run "$work/group" NetForgeCN/demo buddy-latest > "$work/out1" 2>&1; then
	if grep -q 'release create buddy-latest' "$work/gh.log" &&
		grep -q 'SHA256SUMS.buddy' "$work/gh.log"; then
		ok "new release is created with apks and checksums"
	else
		bad "create call missing: $(cat "$work/gh.log")"
	fi
else
	bad "new release failed: $(cat "$work/out1")"
fi

# --- 2. existing release: clobber + prune stale assets --------------------
: > "$work/gh.log"
touch "$work/existing"
# Make gh release view --json return one stale asset name.
cat > "$bin/gh" <<'EOF'
#!/bin/sh
echo "$*" >> "$GH_LOG"
case "$1 $2" in
	"release view")
		[ -f "$GH_EXISTING" ] || exit 1
		case "$*" in
			*--json*) echo 'stale-old.apk' ;;
		esac
		exit 0
		;;
esac
exit 0
EOF
chmod +x "$bin/gh"
if run "$work/group" NetForgeCN/demo buddy-latest > "$work/out2" 2>&1; then
	grep -q -- '--clobber' "$work/gh.log" &&
		ok "existing release is updated with --clobber" ||
		bad "upload without --clobber: $(cat "$work/gh.log")"
	grep -q 'delete-asset buddy-latest stale-old.apk' "$work/gh.log" &&
		ok "stale assets are removed" ||
		bad "stale asset not deleted: $(cat "$work/gh.log")"
else
	bad "existing release update failed: $(cat "$work/out2")"
fi

# --- 3. invalid tag refused ------------------------------------------------
: > "$work/gh.log"
touch "$work/existing"
if run "$work/group" NetForgeCN/demo 'bad tag!' > "$work/out3" 2>&1; then
	bad "invalid tag accepted"
else
	[ ! -s "$work/gh.log" ] &&
		ok "invalid tag is refused before any gh call" ||
		bad "gh was called despite invalid tag"
fi

# --- 4. failing local checksum refuses publication ------------------------
: > "$work/gh.log"
touch "$work/existing"
echo "tampered" > "$apk"
if run "$work/group" NetForgeCN/demo buddy-latest > "$work/out4" 2>&1; then
	bad "tampered apk was published"
else
	[ ! -s "$work/gh.log" ] &&
		ok "tampered apk is refused before any gh call" ||
		bad "gh was called despite checksum failure"
fi

[ "$fail" -eq 0 ] || exit 1
echo "test-release-packages: all checks passed"
