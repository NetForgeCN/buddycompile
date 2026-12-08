#!/bin/sh
# Offline checks for scripts/apk-mtime.sh.
#
# The script patches the apk branch of include/package-pack.mk so the package
# staging directory is normalised to SOURCE_DATE_EPOCH before `apk mkpkg`
# reads it. Two properties matter:
#
#   1. It is idempotent. A reused build tree must not get the patch twice.
#   2. The patch it writes is the one that normalises the timestamps, and it
#      stays in the apk branch of the file (not the opkg one).
set -eu

SCRIPT_DIR=$(CDPATH= cd -- "$(dirname -- "$0")" && pwd)
KIT_DIR=$(CDPATH= cd -- "$SCRIPT_DIR/.." && pwd)
TMP=$(mktemp -d "${TMPDIR:-/tmp}/nf-apk-mtime.XXXXXX")
trap 'rm -rf "$TMP"' EXIT HUP INT TERM

printf '== shell syntax ==\n'
sh -n "$SCRIPT_DIR/apk-mtime.sh"
printf 'apk-mtime.sh syntax OK\n'

# A minimal include/package-pack.mk with the anchor line the patch needs.
FAKE_TREE="$TMP/tree"
mkdir -p "$FAKE_TREE/include"
cat > "$FAKE_TREE/include/package-pack.mk" <<'MK'
define Package/xxx/compile
	$(RSTRIP) $$(IDIR_$(1))
	$(FAKEROOT) $(STAGING_DIR_HOST)/bin/apk mkpkg \
	  --files "$$(IDIR_$(1))" \
	  --output "$$(PACK_$(1))"
endef
MK

printf '== the patch is applied once ==\n'
sh "$SCRIPT_DIR/apk-mtime.sh" "$FAKE_TREE" >/dev/null
grep -q 'buddycompile: normalise apk package mtimes' \
	"$FAKE_TREE/include/package-pack.mk" || {
	printf 'FAIL: the patch marker is missing\n' >&2
	exit 1
}
[ "$(grep -c 'buddycompile: normalise apk package mtimes' "$FAKE_TREE/include/package-pack.mk")" -eq 1 ] || {
	printf 'FAIL: the patch was applied more than once\n' >&2
	exit 1
}

printf '== the patch normalises the mtimes ==\n'
grep -q 'SOURCE_DATE_EPOCH' "$FAKE_TREE/include/package-pack.mk" || {
	printf 'FAIL: the patch does not use SOURCE_DATE_EPOCH\n' >&2
	exit 1
}
grep -q 'touch -hcd' "$FAKE_TREE/include/package-pack.mk" || {
	printf 'FAIL: the patch does not set the timestamps\n' >&2
	exit 1
}
grep -q 'IDIR_\$(1)' "$FAKE_TREE/include/package-pack.mk" || {
	printf 'FAIL: the patch does not touch the staging directory\n' >&2
	exit 1
}

printf '== running it again changes nothing ==\n'
cp "$FAKE_TREE/include/package-pack.mk" "$TMP/patched.mk"
sh "$SCRIPT_DIR/apk-mtime.sh" "$FAKE_TREE" >/dev/null
cmp "$TMP/patched.mk" "$FAKE_TREE/include/package-pack.mk" || {
	printf 'FAIL: a second run modified the file\n' >&2
	exit 1
}
[ "$(grep -c 'buddycompile: normalise apk package mtimes' "$FAKE_TREE/include/package-pack.mk")" -eq 1 ] || {
	printf 'FAIL: the patch was applied twice\n' >&2
	exit 1
}

printf '== the state file records the outcome ==\n'
grep -q '^PATCHED=' "$FAKE_TREE/.buddy-apk-mtime.state" || {
	printf 'FAIL: the state file does not record PATCHED\n' >&2
	exit 1
}

printf '== a tree without the anchor is refused ==\n'
BARE="$TMP/bare"
mkdir -p "$BARE/include"
printf 'nothing to patch here\n' > "$BARE/include/package-pack.mk"
if sh "$SCRIPT_DIR/apk-mtime.sh" "$BARE" >/dev/null 2>&1; then
	printf 'FAIL: a tree without the anchor line was accepted\n' >&2
	exit 1
fi

printf '== a tree without include/package-pack.mk is refused ==\n'
if sh "$SCRIPT_DIR/apk-mtime.sh" "$TMP/nonexistent" >/dev/null 2>&1; then
	printf 'FAIL: a missing tree was accepted\n' >&2
	exit 1
fi

printf 'ALL APK-MTIME CHECKS PASSED\n'
