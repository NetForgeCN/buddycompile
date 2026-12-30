#!/bin/sh
# Verify cached vendor binaries (daeuniverse + airplay2) against pinned SHA-256.
# vendor/ is a gitignored local cache populated by fetch-vendor.sh from the
# immutable upstream release URLs recorded in pins/*.mk; this script fills any
# missing cache entries before checking their hashes.
# Portable across macOS (shasum) and Linux (sha256sum).
set -eu
KIT_DIR=$(cd "$(dirname "$0")/.." && pwd)
cd "$KIT_DIR"

sh scripts/fetch-vendor.sh >/dev/null

if command -v sha256sum >/dev/null 2>&1; then
	HASH_CMD="sha256sum"
elif command -v shasum >/dev/null 2>&1; then
	HASH_CMD="shasum -a 256"
else
	echo "check-vendor: no sha256sum/shasum found" >&2
	exit 1
fi

fail=0

# check_vendor <pins-file> <vendor-dir> <var-prefix> <keys...>
# Reads <PREFIX>_ASSET_<KEY> and <PREFIX>_HASH_<KEY> from the pins file and
# verifies vendor/<file> hashes to the pinned value.
check_vendor() {
	pins=$1
	vendor=$2
	prefix=$3
	shift 3
	for k in "$@"; do
		asset=$(grep "^${prefix}_ASSET_${k}:=" "$pins" | cut -d= -f2)
		want=$(grep "^${prefix}_HASH_${k}:=" "$pins" | cut -d= -f2)
		if [ -z "$asset" ] || [ -z "$want" ]; then
			echo "FAIL ${prefix}_${k}: pin missing in $pins"
			fail=1
			continue
		fi
		file="$vendor/$asset"
		if [ ! -f "$file" ]; then
			echo "FAIL ${prefix}_${k}: missing $file"
			fail=1
			continue
		fi
		got=$($HASH_CMD "$file" | awk '{print $1}')
		if [ "$got" = "$want" ]; then
			echo "ok   ${prefix}_${k}: $asset"
		else
			echo "FAIL ${prefix}_${k}: hash mismatch (got $got want $want)"
			fail=1
		fi
	done
}

check_vendor pins/daeuniverse.mk vendor/daeuniverse DAEU LUCI I18N HONK DAE
check_vendor pins/airplay2.mk    vendor/airplay2    AIRPLAY2 LUCI I18N AIRPLAY2 NQPTP

[ "$fail" -eq 0 ] || { echo "check-vendor: FAILED"; exit 1; }
echo "check-vendor: all binaries match pins"
