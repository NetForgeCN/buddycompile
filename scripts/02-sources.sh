#!/bin/sh
# Stage 2: fetch OpenWrt source + feeds, then inject buddycompile packages.
# Run ON THE BUILD MACHINE. Idempotent: safe to re-run.
# Usage: 02-sources.sh <openwrt-dir> <kit-dir>
set -eu
OWRT_DIR=${1:?usage: 02-sources.sh <openwrt-dir> <kit-dir>}
KIT_DIR=${2:?usage: 02-sources.sh <openwrt-dir> <kit-dir>}
KIT_DIR=$(cd "$KIT_DIR" && pwd)

# Absolute target, resolved BEFORE anything is cloned. A bare `openwrt` used to
# be resolved silently against the caller's cwd, so `--stage sources openwrt`
# buried a full checkout inside the kit -- exactly what the guard below forbids.
abspath() {
	case "$1" in
		/*) _p=$1 ;;
		*) _p=$(pwd)/$1 ;;
	esac
	_d=$(dirname "$_p")
	_b=$(basename "$_p")
	# Canonicalize the parent when it exists; the target itself usually does not
	# yet (that is why we are cloning), so `..` is folded on the parent only.
	if _c=$(cd "$_d" 2>/dev/null && pwd); then
		printf '%s/%s\n' "$_c" "$_b"
	else
		printf '%s\n' "$_p"
	fi
}
OWRT_DIR=$(abspath "$OWRT_DIR")

# Never create the tree inside the kit. It is ~2GB of source and ~19GB built, it
# carries its own .git, and .gitignore is the only thing standing between it and
# a `git add -f` or a `git clean -xdf`. Put it beside the kit instead:
#   <kit>/../openwrt   ->   sh scripts/build.sh --stage sources ../openwrt
case "$OWRT_DIR/" in
	"$KIT_DIR"/*)
		echo "sources: refusing to create the OpenWrt tree inside the kit:" >&2
		echo "           $OWRT_DIR" >&2
		echo "sources: pass a path outside the kit instead, e.g.:" >&2
		echo "           sh scripts/build.sh --stage sources ../openwrt" >&2
		# `mv a b` with b already a directory would nest it (b/a), so only
		# suggest that target when it is free.
		_sibling="$(dirname "$KIT_DIR")/openwrt"
		if [ -e "$_sibling" ]; then
			echo "sources: $_sibling is taken as well -- move it somewhere explicit:" >&2
			echo "           mv \"$OWRT_DIR\" /path/to/openwrt" >&2
		else
			echo "sources: already have one in there? move it out first:" >&2
			echo "           mv \"$OWRT_DIR\" \"$_sibling\"" >&2
		fi
		exit 1
		;;
esac

echo "[2/4] sources: openwrt=$OWRT_DIR kit=$KIT_DIR"

# 2a. Fetch or verify the pinned OpenWrt tree. The helper is shared with CI
#     (build.yml calls the same script), so both paths compile the same commit:
#     it clones OPENWRT_TAG and then compares HEAD with OPENWRT_COMMIT from
#     pins/openwrt.mk. A tree that drifted, or a re-cut upstream release, fails
#     here instead of silently building sources nobody pinned.
sh "$KIT_DIR/scripts/openwrt-source.sh" "$OWRT_DIR"

# The clone created the directory, so resolve symlinks once more: everything
# below (feeds, prepare.sh) resolves paths from inside the tree, and a symlinked
# kit-parent would otherwise produce two different spellings of the same tree.
OWRT_DIR=$(cd "$OWRT_DIR" && pwd)

cd "$OWRT_DIR"

# 2b. Feeds: local package dirs are copied directly by prepare.sh, so no
#     extra feed registration is needed. `feeds update -a` restores the
#     official v2ray-geodata, which 2c removes again.
./scripts/feeds update -a

# 2c. Inject third-party packages BEFORE feeds install (removes official geodata,
#     copies all package/ dirs into package/, seeds dl/ from vendor/).
"$KIT_DIR/scripts/prepare.sh" "$OWRT_DIR"

# 2d. Install feeds, then inject again. feeds install recreates symlinks in
#     package/feeds/, and can restore the official geodata symlink.
./scripts/feeds install -a
"$KIT_DIR/scripts/prepare.sh" "$OWRT_DIR"

echo "[2/4] done: sources + third-party packages ready"
echo "  next: run 03-config.sh to create or edit .config"
