#!/bin/sh
# Behavioural test for scripts/release-assets.sh.
#
# What this locks down: the CI artifact carries bin/packages/ as well, so
# publishing it unchanged would put the whole apk feed into the release and
# hand the downloader a SHA256SUMS that references files which are not there.
# The release file set must be pruned and re-checksummed over exactly what is
# uploaded, or `sha256sum -c` fails on a perfectly good image.
#
# Run: sh scripts/test-release-assets.sh
set -eu
KIT_DIR=$(cd "$(dirname "$0")/.." && pwd)
work=$(mktemp -d "${TMPDIR:-/tmp}/release-assets-test.XXXXXX")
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

# --- fake CI artifact tree -------------------------------------------------
make_tree() { # $1=artifact dir
	mkdir -p "$1/packages/x86_64/base"
	printf 'apk-bytes\n' > "$1/packages/x86_64/base/dae-1.0.apk"
	printf 'image-bytes\n' > "$1/openwrt-x86-64-generic-squashfs-combined-efi.img.gz"
	printf 'kernel-bytes\n' > "$1/openwrt-x86-64-generic-kernel.bin"
	printf 'manifest\n' > "$1/openwrt-x86-64-generic.manifest"
	printf 'buildinfo\n' > "$1/openwrt-x86-64-generic.buildinfo"
	printf 'upstream-checksums\n' > "$1/sha256sums"
	printf '{"profiles":[]}\n' > "$1/profiles.json"
	# The aggregated list from collect-artifacts.sh covers packages/ too; it
	# must never be shipped as-is next to a pruned file set.
	printf 'deadbeef  ./packages/x86_64/base/dae-1.0.apk\n' > "$1/SHA256SUMS.all"
}

make_tree "$work/artifacts"
out="$work/release"
if sh "$KIT_DIR/scripts/release-assets.sh" "$work/artifacts" "$out" > "$work/log" 2>&1; then
	ok "accepts a normal artifact tree"
else
	bad "refused a normal artifact tree"
	cat "$work/log" >&2
fi

# --- 1. the firmware files survive ----------------------------------------
for f in openwrt-x86-64-generic-squashfs-combined-efi.img.gz \
	openwrt-x86-64-generic-kernel.bin \
	openwrt-x86-64-generic.manifest \
	openwrt-x86-64-generic.buildinfo \
	profiles.json \
	sha256sums; do
	if [ -f "$out/$f" ]; then
		ok "shipped $f"
	else
		bad "missing $f"
	fi
done

# --- 2. the package feed stays behind -------------------------------------
if [ ! -e "$out/packages" ]; then
	ok "apk feed not published in the release"
else
	bad "the whole package feed was copied into the release"
fi

# --- 3. the artifact's own aggregate is not shipped -----------------------
if [ ! -e "$out/SHA256SUMS.all" ]; then
	ok "artifact SHA256SUMS.all not republished"
else
	bad "republished a list that references files the release does not carry"
fi

# --- 4. a release-specific list is produced, and it does not describe itself
if [ -f "$out/SHA256SUMS.release" ]; then
	ok "release checksum list written"
	if grep -q 'SHA256SUMS' "$out/SHA256SUMS.release"; then
		bad "SHA256SUMS.release lists itself"
	else
		ok "SHA256SUMS.release does not list itself"
	fi
	if grep -q 'dae-1.0.apk' "$out/SHA256SUMS.release"; then
		bad "release list still references a package that was not uploaded"
	else
		ok "release list references only uploaded files"
	fi
else
	bad "SHA256SUMS.release missing"
fi

# --- 5. what was written verifies -----------------------------------------
if (
	cd "$out"
	$SHA -c SHA256SUMS.release >/dev/null 2>&1
); then
	ok "release checksums verify"
else
	bad "release checksums do not verify"
fi

# --- 6. a re-run does not leave the previous file set behind --------------
printf 'stale\n' > "$out/leftover-from-last-run.txt"
sh "$KIT_DIR/scripts/release-assets.sh" "$work/artifacts" "$out" > "$work/log2" 2>&1 ||
	bad "second run failed"
if [ ! -e "$out/leftover-from-last-run.txt" ]; then
	ok "re-running clears the previous file set"
else
	bad "a file from the previous run survived"
fi

# --- 7. a tree with no image fails loudly --------------------------------
mkdir -p "$work/packages-only/packages/x86_64/base"
printf 'apk\n' > "$work/packages-only/packages/x86_64/base/dae-1.0.apk"
if sh "$KIT_DIR/scripts/release-assets.sh" "$work/packages-only" "$work/out-empty" \
	> "$work/log3" 2>&1; then
	bad "accepted an artifact with no firmware image"
else
	grep -q 'no firmware image' "$work/log3" &&
		ok "fails when the artifact has no image" ||
		bad "failed for the wrong reason: $(tail -n 1 "$work/log3")"
fi

# --- 8. a missing source directory fails loudly --------------------------
if sh "$KIT_DIR/scripts/release-assets.sh" "$work/nope" "$work/out-nope" \
	> "$work/log4" 2>&1; then
	bad "accepted a missing artifact directory"
else
	grep -q 'is not a directory' "$work/log4" &&
		ok "fails on a missing artifact directory" ||
		bad "failed for the wrong reason: $(tail -n 1 "$work/log4")"
fi

# --- 9. the output directory is never the source or a root path ----------
if sh "$KIT_DIR/scripts/release-assets.sh" "$work/artifacts" "$work/artifacts" \
	> "$work/log5" 2>&1; then
	bad "allowed output == input (would delete the artifact)"
else
	grep -q 'must differ' "$work/log5" &&
		ok "refuses to overwrite its own input" ||
		bad "failed for the wrong reason: $(tail -n 1 "$work/log5")"
fi
if sh "$KIT_DIR/scripts/release-assets.sh" "$work/artifacts" / \
	> "$work/log6" 2>&1; then
	bad "allowed / as the output directory"
else
	grep -q 'refusing' "$work/log6" &&
		ok "refuses a root output path" ||
		bad "failed for the wrong reason: $(tail -n 1 "$work/log6")"
fi

# --- 9b. an output that normalises back onto the input is refused ----------
# `artifacts/../artifacts` is a different STRING but the same directory, and
# the script wipes OUT before reading SRC. String comparison alone used to let
# this through and delete the whole artifact tree.
if sh "$KIT_DIR/scripts/release-assets.sh" "$work/artifacts" \
	"$work/artifacts/../artifacts" > "$work/log5b" 2>&1; then
	bad "allowed an output path that normalises onto the input"
else
	grep -q 'must differ' "$work/log5b" &&
		ok "refuses a ../ alias of the input directory" ||
		bad "failed for the wrong reason: $(tail -n 1 "$work/log5b")"
fi
[ -f "$work/artifacts/openwrt-x86-64-generic.manifest" ] &&
	ok "the input tree survived the rejected run" ||
	bad "the rejected run deleted the input tree"

# --- 10. a tampered file is caught before publishing --------------------
cp -a "$out" "$work/tampered"
printf 'changed after hashing\n' >> "$work/tampered/openwrt-x86-64-generic.manifest"
if (
	cd "$work/tampered"
	$SHA -c SHA256SUMS.release >/dev/null 2>&1
); then
	bad "checksum verification misses a modified file"
else
	ok "a modified image no longer verifies"
fi

[ "$fail" -eq 0 ] || {
	echo "test-release-assets: FAILED" >&2
	exit 1
}
echo "test-release-assets: all checks passed"
