#!/bin/sh
# Behavioural test for scripts/openwrt-source.sh.
#
# Uses a throwaway local repository as "upstream" (no network), with a tag on
# an older commit than HEAD -- exactly the shape of a re-cut release. The
# point is to prove the commit check actually fails, not that grep finds the
# word "rev-parse" in a script.
#
# Run: sh scripts/test-openwrt-pin.sh
set -eu
KIT_DIR=$(cd "$(dirname "$0")/.." && pwd)
work=$(mktemp -d "${TMPDIR:-/tmp}/owrt-pin-test.XXXXXX")
trap 'rm -rf "$work"' EXIT HUP INT TERM
fail=0
ok() { echo "ok   $1"; }
bad() {
	echo "FAIL $1" >&2
	fail=1
}

git_id() { # $1=repo, rest=git arguments
	_repo=$1
	shift
	git -C "$_repo" -c user.name=test -c user.email=test@example.invalid "$@"
}

# --- fake upstream ---------------------------------------------------------
mkdir -p "$work/upstream"
git -C "$work/upstream" init -q -b main
git_id "$work/upstream" commit -q --allow-empty -m "release"
git -C "$work/upstream" tag v9.9.9
pinned=$(git -C "$work/upstream" rev-parse HEAD)
git_id "$work/upstream" commit -q --allow-empty -m "after the release"
moved=$(git -C "$work/upstream" rev-parse HEAD)
url=file://$work/upstream

write_pin() { # $1=dir $2=tag $3=commit
	mkdir -p "$1"
	printf 'OPENWRT_TAG:=%s\nOPENWRT_COMMIT:=%s\n' "$2" "$3" > "$1/openwrt.mk"
}

write_pin "$work/pins-ok" v9.9.9 "$pinned"
write_pin "$work/pins-moved" v9.9.9 "$moved"
write_pin "$work/pins-short" v9.9.9 abc1234

run() { # $1=pins dir, rest=args
	pins=$1
	shift
	PINS_DIR="$pins" OPENWRT_URL="$url" sh "$KIT_DIR/scripts/openwrt-source.sh" "$@" 2>&1
}

# --- 1. matching pin clones ------------------------------------------------
if run "$work/pins-ok" "$work/dest1" > "$work/out1" 2>&1; then
	if [ "$(git -C "$work/dest1" rev-parse HEAD)" = "$pinned" ]; then
		ok "clones the pinned commit"
	else
		bad "cloned the wrong commit"
	fi
else
	bad "refused a matching pin"
	cat "$work/out1" >&2
fi

# --- 2. re-running on an existing tree is a no-op --------------------------
if run "$work/pins-ok" "$work/dest1" > "$work/out2" 2>&1; then
	grep -q 'existing tree' "$work/out2" && ok "accepts an existing tree at the pin" ||
		bad "did not recognise the existing tree"
else
	bad "refused an existing tree at the pin"
fi

# --- 3. re-cut tag: clone succeeds, commit check must fail -----------------
if run "$work/pins-moved" "$work/dest2" > "$work/out3" 2>&1; then
	bad "accepted a tag pointing at a different commit"
else
	grep -q 'not the pinned commit' "$work/out3" &&
		ok "rejects a re-tagged release" ||
		bad "failed for the wrong reason: $(tail -n 1 "$work/out3")"
fi

# --- 4. existing tree on the wrong commit ----------------------------------
if run "$work/pins-moved" "$work/dest1" > "$work/out4" 2>&1; then
	bad "accepted an existing tree on the wrong commit"
else
	grep -q 'not the pinned commit' "$work/out4" &&
		ok "rejects an existing tree that drifted" ||
		bad "failed for the wrong reason: $(tail -n 1 "$work/out4")"
fi

# --- 5. malformed pins -----------------------------------------------------
if run "$work/pins-short" "$work/dest3" > "$work/out5" 2>&1; then
	bad "accepted a short commit id"
else
	grep -q '40-char sha' "$work/out5" && ok "rejects a short commit id" ||
		bad "failed for the wrong reason: $(tail -n 1 "$work/out5")"
fi

if run "$work/pins-missing" "$work/dest4" > "$work/out6" 2>&1; then
	bad "accepted a missing pin file"
else
	grep -q 'missing' "$work/out6" && ok "rejects a missing pin file" ||
		bad "failed for the wrong reason: $(tail -n 1 "$work/out6")"
fi

[ "$fail" -eq 0 ] || {
	echo "test-openwrt-pin: FAILED" >&2
	exit 1
}
echo "test-openwrt-pin: all checks passed"
