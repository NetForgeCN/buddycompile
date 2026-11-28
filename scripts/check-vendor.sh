#!/bin/sh
# Verify vendored daeuniverse binaries against the pinned SHA-256 values.
# Portable across macOS (shasum) and Linux (sha256sum).
set -eu
KIT_DIR=$(cd "$(dirname "$0")/.." && pwd)
cd "$KIT_DIR"

if command -v sha256sum >/dev/null 2>&1; then
	HASH_CMD="sha256sum"
elif command -v shasum >/dev/null 2>&1; then
	HASH_CMD="shasum -a 256"
else
	echo "check-vendor: no sha256sum/shasum found" >&2
	exit 1
fi

pins=pins/daeuniverse.mk
fail=0
for k in LUCI I18N HONK DAE; do
	asset=$(grep "^DAEU_ASSET_${k}:=" "$pins" | cut -d= -f2)
	want=$(grep "^DAEU_HASH_${k}:=" "$pins" | cut -d= -f2)
	file="vendor/daeuniverse/$asset"
	if [ ! -f "$file" ]; then
		echo "FAIL $k: missing $file"
		fail=1
		continue
	fi
	got=$($HASH_CMD "$file" | awk '{print $1}')
	if [ "$got" = "$want" ]; then
		echo "ok   $k: $asset"
	else
		echo "FAIL $k: hash mismatch (got $got want $want)"
		fail=1
	fi
done

[ "$fail" -eq 0 ] || { echo "check-vendor: FAILED"; exit 1; }
echo "check-vendor: all 4 binaries match pins"
