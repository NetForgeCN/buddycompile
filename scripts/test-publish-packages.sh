#!/bin/sh
# Behavioural test for scripts/publish-packages.sh -- the staging step that
# feeds cross-repository package releases. Proves:
#   1. every target repository gets exactly its own apks, including the
#      non-obvious ones (oxidns-core, rules-baseline, lucky core);
#   2. SHA256SUMS.buddy covers exactly those apks and self-verifies;
#   3. a missing package is a hard failure, not a silent omission;
#   4. an output path aliasing the input is refused before anything is wiped.
#
# Run: sh scripts/test-publish-packages.sh
set -eu
KIT_DIR=$(cd "$(dirname "$0")/.." && pwd)
work=$(mktemp -d "${TMPDIR:-/tmp}/publish-pkg-test.XXXXXX")
trap 'rm -rf "$work"' EXIT HUP INT TERM
fail=0
ok() { echo "ok   $1"; }
bad() {
	echo "FAIL $1" >&2
	fail=1
}

artifact="$work/artifact"
mkdir -p "$artifact/packages/x86_64/base"
mk() { : > "$artifact/packages/x86_64/base/$1"; }
mk luci-app-oxidns-0.2.0-r34.apk
mk luci-i18n-oxidns-zh-cn-0.apk
mk oxidns-core-1.7.1-r1.apk
mk oxidns-rules-baseline-2026.12.03.2013-r2.apk
mk luci-app-hevsocks5-1.0.0-r5.apk
mk luci-i18n-hevsocks5-zh-cn-0.apk
mk luci-app-lucky-1.0.0-r6.apk
mk luci-i18n-lucky-zh-cn-0.apk
mk lucky-3.8.1-r2.apk
# A package owned by nobody must not leak into any group.
mk luci-app-unrelated-1.0.0-r1.apk

if sh "$KIT_DIR/scripts/publish-packages.sh" "$artifact" "$work/out" >"$work/log" 2>&1; then
	ok "staging succeeds on a complete artifact"
else
	bad "staging failed: $(cat "$work/log")"
fi

for repo in luci-app-oxidns luci-app-hevsocks5 luci-app-lucky; do
	[ -d "$work/out/$repo" ] || { bad "$repo group missing"; continue; }
	if grep -q 'luci-app-unrelated' "$work/out/$repo/SHA256SUMS.buddy"; then
		bad "$repo leaked an unrelated package"
	else
		ok "$repo contains only its own packages"
	fi
	if (cd "$work/out/$repo" && sha256sum -c SHA256SUMS.buddy >/dev/null 2>&1); then
		ok "$repo checksum list verifies"
	else
		bad "$repo checksum list does not verify"
	fi
done

expected_oxidns=4
expected_hev=2
expected_lucky=3
for pair in "luci-app-oxidns:$expected_oxidns" "luci-app-hevsocks5:$expected_hev" "luci-app-lucky:$expected_lucky"; do
	repo=${pair%%:*}
	want=${pair#*:}
	got=$(find "$work/out/$repo" -name '*.apk' | wc -l | tr -d ' ')
	[ "$got" = "$want" ] && ok "$repo has $want apks" ||
		bad "$repo has $got apks, expected $want"
done

# --- missing package must fail --------------------------------------------
rm "$artifact/packages/x86_64/base/oxidns-core-1.7.1-r1.apk"
if sh "$KIT_DIR/scripts/publish-packages.sh" "$artifact" "$work/out2" >"$work/log2" 2>&1; then
	bad "missing oxidns-core was silently accepted"
else
	grep -q 'oxidns-core' "$work/log2" &&
		ok "missing package fails with a precise message" ||
		bad "failed for the wrong reason: $(cat "$work/log2")"
fi

# --- aliasing output must be refused --------------------------------------
if sh "$KIT_DIR/scripts/publish-packages.sh" "$artifact" "$artifact/../artifact" >"$work/log3" 2>&1; then
	bad "aliased output path was accepted"
else
	grep -q '不能' "$work/log3" &&
		ok "aliased output path is refused" ||
		bad "failed for the wrong reason: $(cat "$work/log3")"
fi

[ "$fail" -eq 0 ] || exit 1
echo "test-publish-packages: all checks passed"
