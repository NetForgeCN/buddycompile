#!/bin/sh
# Behavioural test for scripts/02-sources.sh: where the OpenWrt tree is allowed
# to land.
#
# The regression this locks down (2026-12-03): the tree path was taken as-is and
# resolved against the caller's cwd, so `sh scripts/build.sh --stage sources
# openwrt` -- the form the README itself used -- cloned a 2GB checkout with its
# own .git INSIDE the kit. .gitignore was the only thing between that tree and a
# `git add -f`, which is not a guarantee anyone should rely on.
#
# Two halves:
#   1. a target under <kit-dir> is refused before anything is cloned;
#   2. a target beside the kit is resolved to an absolute sibling and cloned.
#
# Run: sh scripts/test-sources-guard.sh
set -eu
KIT_SRC=$(cd "$(dirname "$0")/.." && pwd)
# `pwd -P`: macOS hands out /var/folders/... from mktemp but reports
# /private/var/... once you cd into it, and the assertions below compare the
# two spellings.
work=$(cd "$(mktemp -d "${TMPDIR:-/tmp}/sources-guard-test.XXXXXX")" && pwd -P)
trap 'rm -rf "$work"' EXIT HUP INT TERM
fail=0
ok() { echo "ok   $1"; }
bad() {
	echo "FAIL $1" >&2
	fail=1
}

# --- fake kit --------------------------------------------------------------
# <work>/parent/buddycompile = the kit, <work>/parent/openwrt = where the tree
# is supposed to land (sibling), <work>/parent/buddycompile/openwrt = the
# mistake being tested.
kit="$work/parent/buddycompile"
mkdir -p "$kit/scripts"
cp "$KIT_SRC/scripts/02-sources.sh" "$kit/scripts/"
cat > "$kit/scripts/openwrt-source.sh" <<'STUB'
#!/bin/sh
# Stand-in for the real clone (2GB, network): record where it was asked to
# clone, then produce just enough of a tree for 02-sources.sh to continue.
printf '%s\n' "$1" >> "$CLONE_LOG"
mkdir -p "$1/scripts"
printf '#!/bin/sh\necho "feeds $*"\n' > "$1/scripts/feeds"
chmod +x "$1/scripts/feeds"
STUB
cat > "$kit/scripts/prepare.sh" <<'STUB'
#!/bin/sh
echo "prepare: stub $1"
STUB
chmod +x "$kit/scripts/openwrt-source.sh" "$kit/scripts/prepare.sh"

CLONE_LOG="$work/clone.log"
export CLONE_LOG
: > "$CLONE_LOG"

# --- 1. a bare `openwrt` (the old README form) is refused ------------------
rc=0
out=$(cd "$kit" && sh scripts/02-sources.sh openwrt "$kit" 2>&1) || rc=$?

if [ "$rc" -ne 0 ]; then
	ok "an in-kit target is refused (rc=$rc)"
else
	bad "02-sources.sh accepted a target inside the kit"
	printf '%s\n' "$out" | tail -n 5 >&2
fi

if printf '%s\n' "$out" | grep -q 'refusing to create the OpenWrt tree inside the kit'; then
	ok "the refusal says why"
else
	bad "no explanation for the refusal"
	printf '%s\n' "$out" | tail -n 5 >&2
fi

if printf '%s\n' "$out" | grep -q -- '--stage sources \.\./openwrt'; then
	ok "the refusal prints the command that works"
else
	bad "the refusal does not say what to run instead"
	printf '%s\n' "$out" | tail -n 8 >&2
fi

if [ ! -s "$CLONE_LOG" ]; then
	ok "nothing was cloned before the refusal"
else
	bad "it cloned first and complained afterwards: $(cat "$CLONE_LOG")"
fi

if [ ! -d "$kit/openwrt" ]; then
	ok "no tree was created inside the kit"
else
	bad "a tree was created inside the kit anyway"
fi

# --- 2. absolute path inside the kit is refused too ------------------------
rc=0
out=$(cd "$kit" && sh scripts/02-sources.sh "$kit/openwrt" "$kit" 2>&1) || rc=$?
if [ "$rc" -ne 0 ] && [ ! -s "$CLONE_LOG" ]; then
	ok "an absolute in-kit target is refused as well"
else
	bad "an absolute in-kit target slipped through (rc=$rc)"
fi

# --- 3. `../openwrt` resolves to the sibling and clones there -------------
rc=0
out=$(cd "$kit" && sh scripts/02-sources.sh ../openwrt "$kit" 2>&1) || rc=$?
if [ "$rc" -eq 0 ]; then
	ok "a sibling target is accepted (rc=0)"
else
	bad "a sibling target was rejected (rc=$rc)"
	printf '%s\n' "$out" | tail -n 8 >&2
fi

if [ "$(cat "$CLONE_LOG" 2>/dev/null | tail -n 1)" = "$work/parent/openwrt" ]; then
	ok "the clone target was made absolute: <parent>/openwrt"
else
	bad "clone target is not the absolute sibling: $(tail -n 1 "$CLONE_LOG" 2>/dev/null)"
fi

if [ -f "$work/parent/openwrt/scripts/feeds" ] && [ ! -d "$kit/openwrt" ]; then
	ok "the tree landed beside the kit, never inside it"
else
	bad "the tree landed in the wrong place"
fi

# The banner must show the absolute path: the whole complaint was that the
# destination used to be invisible until 2GB had been written.
if printf '%s\n' "$out" | grep -q "sources: openwrt=$work/parent/openwrt "; then
	ok "the banner prints the resolved absolute path"
else
	bad "the banner still hides where the tree goes"
	printf '%s\n' "$out" | head -n 3 >&2
fi

[ "$fail" -eq 0 ] || {
	echo "test-sources-guard: FAILED" >&2
	exit 1
}
echo "test-sources-guard: all checks passed"
