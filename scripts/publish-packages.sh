#!/bin/sh
# Pick the packages that belong to each of our own LuCI repositories out of a
# firmware artifact and stage them, with a checksum list, for cross-repo
# publication by the CI job.
#
#   scripts/publish-packages.sh <artifacts-dir> <out-dir>
#
# The firmware artifact keeps bin/packages/ whole (that is deliberate: it is a
# usable local package feed). A Release in another repository needs only the
# handful of apks that repository owns. This script never talks to GitHub; it
# produces one directory per repository, verifies every glob matched, and
# writes a SHA256SUMS.buddy list that the downloader can check.
#
# Layout produced:
#   <out>/
#     luci-app-oxidns/    *.apk + SHA256SUMS.buddy
#     luci-app-hevsocks5/ *.apk + SHA256SUMS.buddy
#     luci-app-lucky/     *.apk + SHA256SUMS.buddy
set -eu

SRC=${1:?usage: publish-packages.sh <artifacts-dir> <out-dir>}
OUT=${2:?usage: publish-packages.sh <artifacts-dir> <out-dir>}
[ -d "$SRC" ] || { echo "publish-packages: $SRC 不是目录" >&2; exit 1; }

# Same canonicalisation guard as release-assets.sh: OUT is wiped, so a typo
# that aliases SRC must be refused before rm -rf runs.
canonical() {
	case "$1" in
		/*) _p=$1 ;;
		*)  _p=$PWD/$1 ;;
	esac
	_d=$(dirname "$_p")
	_b=$(basename "$_p")
	if _c=$(cd "$_d" 2>/dev/null && pwd -P); then
		printf '%s/%s\n' "$_c" "$_b"
	else
		printf '%s\n' "$_p"
	fi
}
SRC_ABS=$(cd "$SRC" && pwd -P)
OUT_ABS=$(canonical "$OUT")
case "$OUT_ABS/" in
	"$SRC_ABS"/*) echo "publish-packages: 输出目录不能位于输入目录内" >&2; exit 1 ;;
esac
case "$SRC_ABS/" in
	"$OUT_ABS"/*) echo "publish-packages: 输入目录不能位于输出目录内" >&2; exit 1 ;;
esac
[ "$SRC_ABS" != "$OUT_ABS" ] || {
	echo "publish-packages: 输入与输出必须是不同目录" >&2; exit 1
}

if command -v sha256sum >/dev/null 2>&1; then
	SHA="sha256sum"
else
	SHA="shasum -a 256"
fi

rm -rf "$OUT"
mkdir -p "$OUT"

# Each line: <target-repo>|<glob>|<glob>...  Every glob must match at least one
# file; a package that disappeared from the build is a release blocker, not
# something to silently omit. `oxidns-core` and `oxidns-rules-baseline` are
# part of the OxiDNS product even though they come from separate Makefiles.
copy_group() {
	repo=$1
	shift
	destdir="$OUT/$repo"
	mkdir -p "$destdir"
	matched=0
	for pattern in "$@"; do
		# A quoted "$pattern" is a literal string to the shell, so shell glob
		# expansion never sees its `*`. Hand the pattern to find -name instead.
		hits=$(find "$SRC/packages" -type f -name "$pattern" 2>/dev/null)
		if [ -z "$hits" ]; then
			echo "publish-packages: ${repo} 缺少 ${pattern}（构建产物里找不到）" >&2
			exit 1
		fi
		for f in $hits; do
			cp -a "$f" "$destdir/"
			matched=$((matched + 1))
		done
	done
	[ "$matched" -gt 0 ] || {
		echo "publish-packages: $repo 没有可发布的包" >&2
		exit 1
	}

	# Same self-reference trap as collect-artifacts.sh: build the list outside
	# the directory, then move it in.
	list=$(mktemp "${TMPDIR:-/tmp}/buddy-pkg-sha256.XXXXXX")
	trap 'rm -f "$list"' EXIT HUP INT TERM
	(cd "$destdir" && find . -type f -name '*.apk' -print0 | sort -z | xargs -0 $SHA) > "$list"
	[ -s "$list" ] || { echo "publish-packages: $repo 校验列表为空" >&2; exit 1; }
	mv "$list" "$destdir/SHA256SUMS.buddy"
	trap - EXIT HUP INT TERM
	if ! (cd "$destdir" && $SHA -c SHA256SUMS.buddy >/dev/null); then
		echo "publish-packages: $repo 的 SHA256SUMS.buddy 自校验失败" >&2
		exit 1
	fi
	echo "publish-packages: $repo -> $(find "$destdir" -name '*.apk' | wc -l | tr -d ' ') 个 apk"
}

copy_group luci-app-oxidns \
	'luci-app-oxidns-*.apk' \
	'luci-i18n-oxidns-*.apk' \
	'oxidns-core-*.apk' \
	'oxidns-rules-baseline-*.apk'
copy_group luci-app-hevsocks5 \
	'luci-app-hevsocks5-*.apk' \
	'luci-i18n-hevsocks5-*.apk'
copy_group luci-app-lucky \
	'luci-app-lucky-*.apk' \
	'luci-i18n-lucky-*.apk' \
	'lucky-*.apk'

echo "publish-packages: 已分组到 $OUT"
