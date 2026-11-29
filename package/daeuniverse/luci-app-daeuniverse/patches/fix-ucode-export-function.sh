#!/bin/sh
# Compatibility patch: daeuniverse official apk vs. OpenWrt 25.12 ucode
#
# Problem:
#   usr/share/ucode/daeuniverse_api.uc declares its exports as
#     export function NAME(...) { ... }
#   A function declaration that starts with `export` is parsed as an export
#   statement and must be terminated. The ucode shipped by OpenWrt 25.12
#   (libucode20230711) rejects the form without the semicolon -- "Syntax
#   error: Unexpected token, Expecting ';'" at the closing brace -- so the
#   module fails to load, rpcd never registers the `luci.daeuniverse` ubus
#   object, and every LuCI RPC call returns -32000 "Object not found"
#   (dashboard stuck at "collecting data", core switch button dead).
#
#   Measured in a real 25.12.6 image, loading each form as a module:
#     export function f() { return a; }        -> Syntax error, Expecting ';'
#     export function f() { return a; };       -> loads, f() works
#     function f() { return a; } export { f }; -> loads, f() works
#
# Upstream fixed the same bug on 2026-11-29 (57949fc, "add missing semicolons
# to function declarations in daeuniverse_api.uc") and rebuilt the release
# assets a few hours later. This script therefore uses THEIR form -- append
# `;` to the closing brace -- rather than rewriting the declaration, and it is
# a no-op once the vendored apk already contains the fix. Same reasoning
# either way: do not diverge from upstream source, and never re-patch a file
# that is already correct.
#
# Usage: fix-ucode-export-function.sh <unpacked-root-dir>
set -e

ROOT=${1:?usage: fix-ucode-export-function.sh <unpacked-root-dir>}
API="$ROOT/usr/share/ucode/daeuniverse_api.uc"

if [ ! -f "$API" ]; then
	echo "fix-ucode: ERROR $API not found in apk payload" >&2
	exit 1
fi

EXPORTS=$(grep -c '^export function ' "$API" || true)
if [ "$EXPORTS" -eq 0 ]; then
	echo "fix-ucode: no 'export function' declaration; nothing to do" >&2
	exit 0
fi

# A closing brace at column 0 followed by ';' terminates the export statement.
# When every export is terminated the file already carries the upstream fix.
TERMINATED=$(grep -c '^};' "$API" || true)
if [ "$TERMINATED" -ge "$EXPORTS" ]; then
	echo "fix-ucode: all $EXPORTS export(s) already terminated with ';'; nothing to do" >&2
	exit 0
fi

# Terminate only the export declarations: a function body closes with `}` in
# column 0, while nested blocks are indented, so `^}` cannot belong to an
# if/for body. Already-terminated ones (`^};`) are left alone, which makes the
# transform idempotent.
awk '
	/^export function[[:space:]]/ { inexport = 1; print; next }
	inexport && /^};$/         { inexport = 0; print; next }
	inexport && /^}$/          { print "};"; fixed++; inexport = 0; next }
	{ print }
	END {
		if (fixed == 0) {
			print "fix-ucode: no unterminated export found; file unchanged" > "/dev/stderr"
			exit 3
		}
		printf "fix-ucode: terminated %d export function(s)\n", fixed > "/dev/stderr"
	}
' "$API" > "$API.fixed" || {
	rc=$?
	rm -f "$API.fixed"
	[ "$rc" -eq 3 ] && exit 0
	exit "$rc"
}
mv "$API.fixed" "$API"

# The point of the patch is that every export is terminated now. If that is not
# true the layout changed in a way this script does not understand, and a
# silently broken firmware must not ship.
STILL=$(grep -c '^export function ' "$API" || true)
DONE=$(grep -c '^};' "$API" || true)
if [ "$DONE" -lt "$STILL" ]; then
	echo "fix-ucode: ERROR $STILL export(s) but only $DONE terminated" >&2
	exit 1
fi
