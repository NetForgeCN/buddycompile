#!/bin/sh
# Offline check for the geo release resolver.
#
# geo_resolve_latest picks the newest published release of the geo repository
# and takes the download URLs and the expected digests from its metadata. The
# digest is what makes the download trustworthy, so a resolver that returns an
# empty or malformed digest would silently disable the verification.
#
# The test feeds recorded GitHub API responses through the real function body
# and checks that it produces the newest tag and the asset digests. It also
# exercises the mixed case: one side default (must follow the release) and one
# side custom (must keep its operator-supplied URL and digest).
#
# The recorded responses live in scripts/fixtures/:
#   geo-releases.json  the /releases?per_page=100 listing
#   geo-release.json   the metadata of one release
set -eu

SCRIPT_DIR=$(CDPATH= cd -- "$(dirname -- "$0")" && pwd)
REPO_DIR=$(CDPATH= cd -- "$SCRIPT_DIR/.." && pwd)
FIXTURES="$SCRIPT_DIR/fixtures"
WORK="$(mktemp -d "${TMPDIR:-/tmp}/nf-geo-resolve.XXXXXX")"
trap 'rm -rf "$WORK"' EXIT HUP INT TERM

command -v python3 >/dev/null 2>&1 || {
	printf 'FAIL: python3 is required\n' >&2
	exit 1
}
for name in geo-releases.json geo-release.json; do
	[ -s "$FIXTURES/$name" ] || {
		printf 'FAIL: missing fixture %s\n' "$name" >&2
		exit 1
	}
done

printf '== extract the functions under test ==\n'
python3 - "$REPO_DIR/root/usr/libexec/rpcd/luci.oxidns" "$WORK/geo-fn.sh" <<'PY'
import pathlib
import sys

source = pathlib.Path(sys.argv[1]).read_text(encoding="utf-8").splitlines(keepends=True)
chunks = []
for target in ("geo_resolve_latest() {", "geo_apply_latest() {"):
    start = None
    for index, line in enumerate(source):
        if line.startswith(target):
            start = index
            break
    if start is None:
        print(f"FAIL: {target} not found", file=sys.stderr)
        raise SystemExit(1)
    end = None
    for index in range(start, len(source)):
        if source[index].rstrip() == "}":
            end = index
            break
    if end is None:
        print(f"FAIL: {target} has no closing brace", file=sys.stderr)
        raise SystemExit(1)
    chunks.append("".join(source[start:end + 1]))
    print(f"extracted {target[:-4]}")
pathlib.Path(sys.argv[2]).write_text("\n".join(chunks), encoding="utf-8")
PY

printf '== the resolver returns the newest tag and the asset digests ==\n'
cat > "$WORK/run.sh" <<'RUNNER'
set -eu
GITHUB_API_BASE="https://api.github.com"
GEO_REPOSITORY="NetForgeCN/v2ray-rules-dat"
WORK_DIR="$1"
TMP_ROOT="$WORK_DIR"
core_progress_log() { :; }
valid_sha256() { case "$1" in *[!0-9a-f]*) return 1 ;; esac; [ "${#1}" -eq 64 ]; }
version_sort() { sort -t. -k1,1n -k2,2n -k3,3n; }
download_file() {
	case "$1" in
		*'/releases?per_page=100'*) cp "$WORK_DIR/fixture-releases.json" "$2" ;;
		*'/releases/tags/'*)       cp "$WORK_DIR/fixture-release.json" "$2" ;;
		*) return 1 ;;
	esac
}
select_release_asset() {
	RELEASE_FILE="$1"; WANT_ASSET="$2"
	SELECT_TAG=""; SELECT_ASSET_NAME=""; SELECT_URL=""; SELECT_SHA256=""; SELECT_SIZE=""
	SELECT_TAG="$(python3 -c "import json;print(json.load(open('$RELEASE_FILE')).get('tag_name',''))")"
	[ -n "$SELECT_TAG" ] || return 1
	python3 - "$RELEASE_FILE" "$WANT_ASSET" > "$WORK_DIR/.sel" <<'PY'
import json, sys
data = json.load(open(sys.argv[1]))
for asset in data.get("assets", []):
    if asset["name"] == sys.argv[2]:
        print(asset["name"])
        print(asset["browser_download_url"])
        print((asset.get("digest") or "").replace("sha256:", ""))
        print(asset["size"])
        break
else:
    sys.exit(1)
PY
	SELECT_ASSET_NAME="$(sed -n '1p' "$WORK_DIR/.sel")"
	SELECT_URL="$(sed -n '2p' "$WORK_DIR/.sel")"
	SELECT_SHA256="$(sed -n '3p' "$WORK_DIR/.sel" | sed 's/^sha256://')"
	SELECT_SIZE="$(sed -n '4p' "$WORK_DIR/.sel")"
	rm -f "$WORK_DIR/.sel"
	[ -n "$SELECT_ASSET_NAME" ] && [ -n "$SELECT_URL" ]
}
. "$WORK_DIR/geo-fn.sh"
geo_resolve_latest "$WORK_DIR"
printf 'TAG=%s\n' "$GEO_LATEST_TAG"
printf 'IP_SHA=%s\n' "$GEO_LATEST_IP_SHA256"
printf 'SITE_SHA=%s\n' "$GEO_LATEST_SITE_SHA256"
printf 'IP_URL=%s\n' "$GEO_LATEST_IP_URL"
printf 'SITE_URL=%s\n' "$GEO_LATEST_SITE_URL"

# A mixed configuration must resolve only the default side and leave the
# custom side (URL and UCI digest) untouched.
CUSTOM_IP_URL="https://example.net/custom/geoip.dat"
CUSTOM_SITE_URL="https://example.net/custom/geosite.dat"
CUSTOM_IP_SHA="aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa"
CUSTOM_SITE_SHA="bbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbb"

EFF_IP="stale-default-ip"; EFF_SITE="$CUSTOM_SITE_URL"
GEOIP_SHA256=""; GEOSITE_SHA256="$CUSTOM_SITE_SHA"
GEOIP_CUSTOM_URL=0; GEOSITE_CUSTOM_URL=1
geo_apply_latest
printf 'MIX_IP=%s\nMIX_SITE=%s\nMIX_IP_SHA=%s\nMIX_SITE_SHA=%s\n' \
	"$EFF_IP" "$EFF_SITE" "$GEOIP_SHA256" "$GEOSITE_SHA256"

EFF_IP="$CUSTOM_IP_URL"; EFF_SITE="stale-default-site"
GEOIP_SHA256="$CUSTOM_IP_SHA"; GEOSITE_SHA256=""
GEOIP_CUSTOM_URL=1; GEOSITE_CUSTOM_URL=0
geo_apply_latest
printf 'REV_IP=%s\nREV_SITE=%s\nREV_IP_SHA=%s\nREV_SITE_SHA=%s\n' \
	"$EFF_IP" "$EFF_SITE" "$GEOIP_SHA256" "$GEOSITE_SHA256"
RUNNER

# geo_resolve_latest writes the API responses to $WORK/geo-releases.json and
# $WORK/geo-release.json. The fixtures must NOT be pre-placed under those
# names: download_file() would then become `cp a a`, which GNU cp (CI) rejects
# while BSD cp (macOS) silently accepts -- a green local run and a red CI.
cp "$FIXTURES/geo-releases.json" "$WORK/fixture-releases.json"
cp "$FIXTURES/geo-release.json" "$WORK/fixture-release.json"
if [ -e "$WORK/geo-releases.json" ] || [ -e "$WORK/geo-release.json" ]; then
	printf 'FAIL: fixtures must not shadow the resolver output files\n' >&2
	exit 1
fi
RESULT="$(sh "$WORK/run.sh" "$WORK")"
printf '%s\n' "$RESULT" | sed 's/^/  /'

# The newest 12-digit tag in the listing is the one the resolver must pick.
EXPECTED_TAG="$(python3 - "$FIXTURES/geo-releases.json" <<'PY'
import json
import re
import sys
tags = [
    release.get("tag_name", "")
    for release in json.load(open(sys.argv[1]))
    if re.fullmatch(r"[0-9]{12}", release.get("tag_name", ""))
]
print(sorted(tags)[-1] if tags else "")
PY
)"
GOT_TAG="$(printf '%s\n' "$RESULT" | sed -n 's/^TAG=//p')"
[ "$GOT_TAG" = "$EXPECTED_TAG" ] || {
	printf 'FAIL: expected tag %s, got %s\n' "$EXPECTED_TAG" "$GOT_TAG" >&2
	exit 1
}

# The digests must match the recorded release metadata exactly. A resolver that
# strips the "sha256:" prefix twice ends up with an empty digest here, and the
# download would then run without verification.
for asset in geoip.dat geosite.dat; do
	EXPECTED="$(python3 - "$FIXTURES/geo-release.json" "$asset" <<'PY'
import json
import sys
data = json.load(open(sys.argv[1]))
for asset in data.get("assets", []):
    if asset["name"] == sys.argv[2]:
        print((asset.get("digest") or "").replace("sha256:", ""))
        break
else:
    print("")
PY
)"
	case "$asset" in
		geoip.dat) KEY=IP_SHA ;;
		geosite.dat) KEY=SITE_SHA ;;
	esac
	GOT="$(printf '%s\n' "$RESULT" | sed -n "s/^$KEY=//p")"
	[ -n "$GOT" ] || {
		printf 'FAIL: %s digest is empty\n' "$asset" >&2
		exit 1
	}
	[ "$GOT" = "$EXPECTED" ] || {
		printf 'FAIL: %s digest mismatch (expected %s, got %s)\n' "$asset" "$EXPECTED" "$GOT" >&2
		exit 1
	}
done

printf '== mixed default/custom sides ==\n'
CUSTOM_IP_URL="https://example.net/custom/geoip.dat"
CUSTOM_SITE_URL="https://example.net/custom/geosite.dat"
CUSTOM_IP_SHA="aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa"
CUSTOM_SITE_SHA="bbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbb"
IP_URL="$(printf '%s\n' "$RESULT" | sed -n 's/^IP_URL=//p')"
SITE_URL="$(printf '%s\n' "$RESULT" | sed -n 's/^SITE_URL=//p')"
IP_SHA="$(printf '%s\n' "$RESULT" | sed -n 's/^IP_SHA=//p')"
SITE_SHA="$(printf '%s\n' "$RESULT" | sed -n 's/^SITE_SHA=//p')"

check_eq() {
	[ "$2" = "$3" ] || {
		printf 'FAIL: %s: expected %s, got %s\n' "$1" "$3" "$2" >&2
		exit 1
	}
}

# GeoIP default + GeoSite custom: only GeoIP moves to the release.
check_eq "mixed GeoIP URL" "$(printf '%s\n' "$RESULT" | sed -n 's/^MIX_IP=//p')" "$IP_URL"
check_eq "mixed GeoIP digest" "$(printf '%s\n' "$RESULT" | sed -n 's/^MIX_IP_SHA=//p')" "$IP_SHA"
check_eq "mixed GeoSite URL" "$(printf '%s\n' "$RESULT" | sed -n 's/^MIX_SITE=//p')" "$CUSTOM_SITE_URL"
check_eq "mixed GeoSite digest" "$(printf '%s\n' "$RESULT" | sed -n 's/^MIX_SITE_SHA=//p')" "$CUSTOM_SITE_SHA"

# GeoIP custom + GeoSite default: the reverse must hold too.
check_eq "mixed GeoSite URL (reverse)" "$(printf '%s\n' "$RESULT" | sed -n 's/^REV_SITE=//p')" "$SITE_URL"
check_eq "mixed GeoSite digest (reverse)" "$(printf '%s\n' "$RESULT" | sed -n 's/^REV_SITE_SHA=//p')" "$SITE_SHA"
check_eq "mixed GeoIP URL (reverse)" "$(printf '%s\n' "$RESULT" | sed -n 's/^REV_IP=//p')" "$CUSTOM_IP_URL"
check_eq "mixed GeoIP digest (reverse)" "$(printf '%s\n' "$RESULT" | sed -n 's/^REV_IP_SHA=//p')" "$CUSTOM_IP_SHA"

printf '== the resolver does not consult the firmware pin ==\n'
if awk '/^geo_resolve_latest\(\) \{/{f=1} f{print} f&&/^\}/{exit}' \
	"$REPO_DIR/root/usr/libexec/rpcd/luci.oxidns" | grep -q 'runtime_pin'; then
	printf 'FAIL: geo_resolve_latest must not read the firmware pin\n' >&2
	exit 1
fi

printf 'ALL GEO RESOLVER CHECKS PASSED\n'
