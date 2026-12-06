#!/bin/sh
# Publish one staged package group to its own repository under a fixed tag,
# replacing the previous asset set on every successful firmware build.
#
#   scripts/release-packages.sh <staged-group> <owner/repo> <tag> [notes-file]
#
# Requires `gh` on PATH and GH_TOKEN in the environment with contents:write on
# <owner/repo>. The workflow calls this once per target repository; each call
# is atomic enough for a release: all assets are uploaded with --clobber, then
# assets no longer produced by this build are removed so the checksum list
# always describes exactly what is downloadable.
set -eu

DIR=${1:?usage: release-packages.sh <staged-group> <owner/repo> <tag> [notes-file]}
REPO=${2:?usage: release-packages.sh <staged-group> <owner/repo> <tag> [notes-file]}
TAG=${3:?usage: release-packages.sh <staged-group> <owner/repo> <tag> [notes-file]}
NOTES=${4:-}
[ -d "$DIR" ] || { echo "release-packages: $DIR 不是目录" >&2; exit 1; }
[ -n "${GH_TOKEN:-}" ] || { echo "release-packages: GH_TOKEN 未设置" >&2; exit 1; }
command -v gh >/dev/null 2>&1 || { echo "release-packages: 找不到 gh" >&2; exit 1; }

case "$TAG" in
	'' | -* | *[!A-Za-z0-9._-]*)
		echo "release-packages: tag 不合法：'$TAG'" >&2
		exit 1
		;;
esac

# Refuse an empty group: publishing nothing would leave a stale release that
# looks current. The staging script already checks this; keep the guard here
# so the two scripts are safe to call independently.
apk_count=$(find "$DIR" -maxdepth 1 -name '*.apk' -type f | wc -l | tr -d ' ')
[ "$apk_count" -gt 0 ] || { echo "release-packages: $DIR 里没有 apk" >&2; exit 1; }
[ -f "$DIR/SHA256SUMS.buddy" ] || {
	echo "release-packages: $DIR 缺少 SHA256SUMS.buddy" >&2
	exit 1
}

# Re-verify locally before touching anything remote. A truncated staged file
# must fail here, not after the old release has been replaced.
(cd "$DIR" && sha256sum -c SHA256SUMS.buddy >/dev/null) || {
	echo "release-packages: 本地校验失败，拒绝发布" >&2
	exit 1
}

notes_args=""
if [ -n "$NOTES" ] && [ -f "$NOTES" ]; then
	notes_args="--notes-file $NOTES"
fi

if [ -z "$notes_args" ]; then
	notes_args="--notes Auto-published from buddycompile firmware build. Assets match the firmware's package set; verify with sha256sum -c SHA256SUMS.buddy."
fi

if gh release view "$TAG" --repo "$REPO" >/dev/null 2>&1; then
	echo "release-packages: $REPO@$TAG 已存在，替换资产"
	# Drop assets this build no longer produces. Without this, a package that
	# was renamed or removed stays downloadable while SHA256SUMS.buddy no
	# longer lists it, and a correct download appears to fail verification.
	for old in $(gh release view "$TAG" --repo "$REPO" --json assets --jq '.assets[].name'); do
		if [ ! -f "$DIR/$old" ]; then
			echo "  移除旧资产：$old"
			gh release delete-asset "$TAG" "$old" --repo "$REPO" -y
		fi
	done
	# shellcheck disable=SC2086
	gh release upload "$TAG" "$DIR"/*.apk "$DIR/SHA256SUMS.buddy" \
		--repo "$REPO" --clobber
	# shellcheck disable=SC2086
	gh release edit "$TAG" --repo "$REPO" $notes_args
else
	echo "release-packages: 在 $REPO 创建 $TAG"
	# shellcheck disable=SC2086
	gh release create "$TAG" "$DIR"/*.apk "$DIR/SHA256SUMS.buddy" \
		--repo "$REPO" --title "$TAG (buddycompile packages)" $notes_args
fi

echo "release-packages: 已发布 ${REPO}@${TAG}（${apk_count} 个 apk）"
