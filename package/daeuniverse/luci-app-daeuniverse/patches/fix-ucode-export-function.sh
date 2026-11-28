#!/bin/sh
# Compatibility patch: daeuniverse official apk vs. OpenWrt 25.12 ucode
#
# Problem:
#   The upstream apk's usr/share/ucode/daeuniverse_api.uc uses
#     export function NAME(...) { ... }
#   The ucode shipped by OpenWrt 25.12 (libucode20230711) cannot parse that
#   form ("Syntax error ... Expecting ';'"), so the module fails to load,
#   rpcd never registers the `luci.daeuniverse` ubus object, and every LuCI
#   RPC call returns -32000 "Object not found" (dashboard stuck at
#   "collecting data", core switch button dead).
#
#   Upstream builds against a newer OpenWrt whose ucode accepts the syntax,
#   so this will not be fixed on their side for our pinned 25.12.6. Patch it
#   at repack time instead.
#
# Fix:
#   export function NAME(      ->  function NAME(
#   append: export { NAME, ... };
#
# Idempotent: if no `export function` remains (already patched, or upstream
# changed the form) the script is a no-op. If the expected module is missing
# entirely it fails loudly, so a future upstream layout change is not silently
# shipped as a broken firmware.
#
# Usage: fix-ucode-export-function.sh <unpacked-root-dir>
set -e

ROOT=${1:?usage: fix-ucode-export-function.sh <unpacked-root-dir>}
API="$ROOT/usr/share/ucode/daeuniverse_api.uc"

if [ ! -f "$API" ]; then
	echo "fix-ucode: ERROR $API not found in apk payload" >&2
	exit 1
fi

if ! grep -q '^export function ' "$API"; then
	echo "fix-ucode: no 'export function' found; nothing to do" >&2
	exit 0
fi

NAMES=""
for name in $(grep '^export function ' "$API" | cut -d' ' -f3 | cut -d'(' -f1); do
	if [ -n "$NAMES" ]; then
		NAMES="$NAMES,$name"
	else
		NAMES="$name"
	fi
done

if [ -z "$NAMES" ]; then
	echo "fix-ucode: could not collect export names; aborting" >&2
	exit 1
fi

sed 's/^export function /function /' "$API" > "$API.fixed"
mv "$API.fixed" "$API"
printf '\nexport { %s };\n' "$NAMES" >> "$API"

echo "fix-ucode: patched daeuniverse_api.uc exports: $NAMES"
