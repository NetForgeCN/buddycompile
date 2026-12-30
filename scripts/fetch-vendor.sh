#!/bin/sh
# Populate the local vendor/ cache with upstream apks pinned by pins/*.mk.
#
# vendor/ is NOT committed to git: keeping 20 MiB apks in commit history made
# full clones grow past 1 GiB. Every asset is pinned to an immutable upstream
# release URL plus its SHA-256 in pins/daeuniverse.mk / pins/airplay2.mk, so
# fetching on demand stays byte-reproducible and never resolves `latest`.
# Once downloaded, the cache is reused offline by prepare.sh and check-vendor.sh.
set -eu
KIT_DIR=$(cd "$(dirname "$0")/.." && pwd)
cd "$KIT_DIR"

if command -v sha256sum >/dev/null 2>&1; then
	HASH_CMD="sha256sum"
elif command -v shasum >/dev/null 2>&1; then
	HASH_CMD="shasum -a 256"
else
	echo "fetch-vendor: no sha256sum/shasum found" >&2
	exit 1
fi

file_hash() {
	$HASH_CMD "$1" | awk '{print $1}'
}

download() {
	url=$1
	dst=$2
	if command -v curl >/dev/null 2>&1; then
		curl -fsSL --retry 3 --connect-timeout 20 "$url" -o "$dst"
	elif command -v wget >/dev/null 2>&1; then
		wget -q -O "$dst" "$url"
	else
		echo "fetch-vendor: neither curl nor wget found" >&2
		return 1
	fi
}

# fetch_group <pins-file> <vendor-dir> <var-prefix> <keys...>
fetch_group() {
	pins=$1
	group=$2
	prefix=$3
	shift 3
	base=$(grep "^${prefix}_UPSTREAM_BASE:=" "$pins" | cut -d= -f2-)
	[ -n "$base" ] || {
		echo "fetch-vendor: ${prefix}_UPSTREAM_BASE missing in $pins" >&2
		return 1
	}
	mkdir -p "vendor/$group"
	for k in "$@"; do
		asset=$(grep "^${prefix}_ASSET_${k}:=" "$pins" | cut -d= -f2-)
		want=$(grep "^${prefix}_HASH_${k}:=" "$pins" | cut -d= -f2-)
		if [ -z "$asset" ] || [ -z "$want" ]; then
			echo "fetch-vendor: ${prefix}_${k}: pin missing in $pins" >&2
			return 1
		fi
		file="vendor/$group/$asset"
		if [ -f "$file" ] && [ "$(file_hash "$file")" = "$want" ]; then
			continue
		fi
		tmp="${file}.tmp.$$"
		if ! download "${base}${asset}" "$tmp"; then
			rm -f "$tmp"
			echo "fetch-vendor: download failed: ${base}${asset}" >&2
			return 1
		fi
		got=$(file_hash "$tmp")
		if [ "$got" != "$want" ]; then
			rm -f "$tmp"
			echo "fetch-vendor: hash mismatch for $asset (got $got want $want)" >&2
			return 1
		fi
		mv -f "$tmp" "$file"
		echo "fetch-vendor: cached $file"
	done
}

fetch_group pins/daeuniverse.mk daeuniverse DAEU LUCI I18N HONK DAE
fetch_group pins/airplay2.mk airplay2 AIRPLAY2 LUCI I18N AIRPLAY2 NQPTP
echo "fetch-vendor: all pinned assets cached"
