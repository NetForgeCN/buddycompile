#!/bin/sh
# Behavioural test for scripts/collect-artifacts.sh.
#
# The regression this locks down: the list of checksums used to be written with
# `> artifacts/SHA256SUMS` from inside artifacts/, so the shell created the
# file first, `find` hashed it while it was still empty, and the published
# SHA256SUMS described itself with the hash of an empty file and no real one.
#
# Run: sh scripts/test-collect.sh
set -eu
KIT_DIR=$(cd "$(dirname "$0")/.." && pwd)
work=$(mktemp -d "${TMPDIR:-/tmp}/collect-test.XXXXXX")
trap 'rm -rf "$work"' EXIT HUP INT TERM
fail=0
ok() { echo "ok   $1"; }
bad() {
	echo "FAIL $1" >&2
	fail=1
}

if command -v sha256sum >/dev/null 2>&1; then
	SHA="sha256sum"
else
	SHA="shasum -a 256"
fi

# --- fake build tree -------------------------------------------------------
make_tree() { # $1=openwrt dir
	mkdir -p "$1/bin/packages/x86_64/base"
	mkdir -p "$1/bin/targets/x86/64"
	printf 'apk-bytes\n' > "$1/bin/packages/x86_64/base/dae-1.0.apk"
	printf 'image-bytes\n' > "$1/bin/targets/x86/64/openwrt-x86-64-generic-squashfs-combined.img.gz"
	printf 'manifest\n' > "$1/bin/targets/x86/64/openwrt-x86-64-generic.manifest"
	printf 'not-an-artifact\n' > "$1/bin/targets/x86/64/leftover.o"
	printf 'checksums\n' > "$1/bin/targets/x86/64/sha256sums"
	# The case patterns match the full path, so a bare `profiles.json` pattern
	# never matched and this file was silently dropped from every artifact.
	printf '{"profiles":[]}\n' > "$1/bin/targets/x86/64/profiles.json"
}

make_tree "$work/openwrt"
out="$work/artifacts"
if sh "$KIT_DIR/scripts/collect-artifacts.sh" "$work/openwrt" "$out" > "$work/log" 2>&1; then
	ok "collects a normal build tree"
else
	bad "refused a normal build tree"
	cat "$work/log" >&2
fi

# --- 1. only the expected files, no build leftovers ------------------------
if [ -f "$out/openwrt-x86-64-generic-squashfs-combined.img.gz" ]; then
	ok "firmware image copied"
else
	bad "firmware image missing"
fi
if [ -f "$out/openwrt-x86-64-generic.manifest" ] && [ -f "$out/sha256sums" ]; then
	ok "manifest and upstream checksums copied"
else
	bad "manifest/upstream checksums missing"
fi
if [ -f "$out/profiles.json" ]; then
	ok "profiles.json copied"
else
	bad "profiles.json missing (image metadata dropped from the artifact)"
fi
if [ -f "$out/packages/x86_64/base/dae-1.0.apk" ]; then
	ok "package feed copied"
else
	bad "package feed missing"
fi
if [ ! -e "$out/leftover.o" ]; then
	ok "unrelated build output not published"
else
	bad "published a file that is not an artifact"
fi

# --- 2. the aggregated list does not describe itself ----------------------
if [ -f "$out/SHA256SUMS.all" ]; then
	if grep -q 'SHA256SUMS' "$out/SHA256SUMS.all"; then
		bad "SHA256SUMS.all lists itself"
	else
		ok "SHA256SUMS.all does not list itself"
	fi
else
	bad "SHA256SUMS.all missing"
fi

# Upstream ships its own lowercase `sha256sums` in the same directory. On a
# case-insensitive filesystem the two names are one path, so writing the
# aggregated list used to replace upstream's file. It must survive untouched.
if [ "$(cat "$out/sha256sums" 2>/dev/null)" = "checksums" ]; then
	ok "upstream sha256sums survives collection"
else
	bad "upstream sha256sums was overwritten"
fi

# --- 3. every listed file verifies ----------------------------------------
if (
	cd "$out"
	$SHA -c SHA256SUMS.all >/dev/null 2>&1
); then
	ok "checksums verify"
else
	bad "checksums do not verify"
fi

# --- 4. re-running does not leave a stale or self-referential entry -------
sh "$KIT_DIR/scripts/collect-artifacts.sh" "$work/openwrt" "$out" > "$work/log2" 2>&1 ||
	bad "second run failed"
lines_before=$(wc -l < "$out/SHA256SUMS.all")
if [ "$lines_before" -eq 5 ] && ! grep -q 'SHA256SUMS' "$out/SHA256SUMS.all"; then
	ok "re-running produces the same five entries"
else
	bad "second run produced $lines_before entries"
fi

# --- 5. an empty build fails loudly ---------------------------------------
mkdir -p "$work/empty/bin/targets/x86/64"
if sh "$KIT_DIR/scripts/collect-artifacts.sh" "$work/empty" "$work/out-empty" \
	> "$work/log3" 2>&1; then
	bad "accepted a tree with no firmware image"
else
	grep -q 'no firmware image' "$work/log3" &&
		ok "fails when no image was produced" ||
		bad "failed for the wrong reason: $(tail -n 1 "$work/log3")"
fi

# --- 6. a tampered artifact is caught before publishing -------------------
cp -a "$out" "$work/tampered"
printf 'changed after hashing\n' >> "$work/tampered/openwrt-x86-64-generic.manifest"
if (
	cd "$work/tampered"
	$SHA -c SHA256SUMS.all >/dev/null 2>&1
); then
	bad "checksum verification misses a modified file"
else
	ok "a modified artifact no longer verifies"
fi

[ "$fail" -eq 0 ] || {
	echo "test-collect: FAILED" >&2
	exit 1
}
echo "test-collect: all checks passed"
