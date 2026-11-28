#!/bin/sh
# Install a PINNED Pulse release, including all available translations.
# This is an optional on-device helper, NOT used by the firmware build.
# The tag is fixed in this self-hosted snapshot; "latest" is never queried.
set -eu

REPO='w9315273/luci-app-pulse'
# Fixed release tag. Bump together with the vendored snapshot in
# package/luci-app-pulse/. Kept off releases/latest so the trust root does
# not move when upstream publishes a new release.
RELEASE_TAG='v1.0.4-2'
# Pinned SHA-256 per asset (from the release page, frozen in this snapshot).
# Verification uses these values, NOT the digest returned by the API, so a
# moved tag / rewritten release cannot become the trust root.
PINNED_SHA256='d0c120de10dd357409b47d0581567c40405897ad5c39e878ab4ac269ce80c360  luci-app-pulse-1.0.4-r2.apk
48da277c02e8266c11c9d99c9235225519eac4a0e9f0ad5aa6eea969bd55305d  luci-i18n-pulse-ko-0.261111.36818.apk
a7310d1f0025af5226cc4506fa8489e88cfb352c7cfe0d085ba8741ca6632310  luci-i18n-pulse-zh-cn-0.261111.36818.apk'
fail() { echo "ERROR: $*" >&2; exit 1; }
[ "$(id -u)" = 0 ] || fail 'Run this script as root.'
for tool in apk uclient-fetch jsonfilter sha256sum; do
 command -v "$tool" >/dev/null 2>&1 || fail "Required command not found: $tool"
done

work=$(mktemp -d /tmp/pulse-install.XXXXXX)
trap 'rm -rf "$work"' 0
trap 'exit 1' HUP INT TERM
fetch() { uclient-fetch -q -O "$2" "$1" || fail "Download failed: $1"; }

echo "Getting the pinned Pulse release ($RELEASE_TAG)..."
fetch "https://api.github.com/repos/$REPO/releases/tags/$RELEASE_TAG" "$work/release.json"
jsonfilter -i "$work/release.json" -e '@.assets[*].browser_download_url' > "$work/assets"
[ -s "$work/assets" ] || fail 'No release assets found.'

# Resolve actual asset names rather than deriving filenames from the tag.
asset() {
 matches=$(grep -E "^https://github.com/$REPO/releases/download/[^/]+/$1$" "$work/assets" || true)
 [ -n "$matches" ] || fail "Missing release asset: $1"
 [ "$(printf '%s\n' "$matches" | wc -l)" -eq 1 ] || fail "Ambiguous release asset: $1"
 printf '%s\n' "$matches"
}
asset 'luci-app-pulse-[A-Za-z0-9._+~-]+[.]apk' > "$work/packages"
grep -E "^https://github.com/$REPO/releases/download/[^/]+/luci-i18n-pulse-[A-Za-z0-9._+~-]+[.]apk$" "$work/assets" >> "$work/packages" || true
set --
while IFS= read -r url; do
 name=${url##*/}
 echo "Downloading $name..."
 fetch "$url" "$work/$name"
 # Verify against the hash frozen in this script, not the API's digest.
 # A hash not present in PINNED_SHA256 refuses installation entirely.
 checksum=$(printf '%s\n' "$PINNED_SHA256" | awk -v n="$name" '$2 == n { print $1 }')
 [ -n "$checksum" ] || fail "Asset not in pinned manifest: $name"
 [ "${#checksum}" -eq 64 ] || fail "Invalid pinned checksum: $name"
 case "$checksum" in *[!0-9a-fA-F]*) fail "Invalid pinned checksum: $name" ;; esac
 printf '%s  %s\n' "$checksum" "$work/$name" | sha256sum -c - || fail "Checksum mismatch: $name"
 set -- "$@" "$work/$name"
done < "$work/packages"

echo 'Installing Pulse...'
# These third-party apks are unsigned, so apk needs --allow-untrusted.
# Integrity is provided by the pinned SHA-256 checks above. Require an
# explicit opt-in so this is never an accidental silent trust relaxation.
[ "${PULSE_ALLOW_UNSIGNED:-0}" = "1" ] || fail "Refusing to install unsigned third-party apks without PULSE_ALLOW_UNSIGNED=1 (integrity was verified against pinned hashes)"
apk add --allow-untrusted "$@"
/etc/init.d/pulse-traffic enable
/etc/init.d/pulse-traffic restart
rm -f /tmp/luci-indexcache /tmp/luci-indexcache.* /tmp/luci-modulecache/*
/etc/init.d/rpcd reload
echo 'Done. Refresh LuCI and open Dashboard.'
