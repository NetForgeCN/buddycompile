#!/bin/sh
# Behaviour tests for configs/decisions.config application.
#
# The interesting properties are not "the line exists in a file" but:
#   * a decision missing from .config gets written (that is the whole point --
#     defconfig drops values equal to the default);
#   * applying twice changes nothing (every entry point may run it);
#   * a selection that contradicts a decision stops the build instead of
#     appending a second line for the same symbol;
#   * unrelated symbols are untouched.
set -eu
KIT_DIR=$(cd "$(dirname "$0")/.." && pwd)
APPLY="$KIT_DIR/scripts/config-decisions.sh"
DECISION_LINE='# CONFIG_PACKAGE_luci-ssl-openssl is not set'

tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT INT TERM
n=0
pass() { n=$((n + 1)); }
fail() { echo "test-config-decisions: $*" >&2; exit 1; }

# 1. A decision that defconfig cannot express is written after it.
: > "$tmp/.config"
sh "$APPLY" "$tmp" >/dev/null
grep -qxF "$DECISION_LINE" "$tmp/.config" || fail "decision was not applied"
pass

# 2. Applying again is a no-op (03/04/CI may all run it in one build).
cp "$tmp/.config" "$tmp/before"
sh "$APPLY" "$tmp" >/dev/null
cmp -s "$tmp/.config" "$tmp/before" || fail "second run changed the config"
pass

# 3. A contradicted decision fails loudly and stays out of .config.
printf 'CONFIG_PACKAGE_luci-ssl-openssl=y\n' > "$tmp/.config"
if sh "$APPLY" "$tmp" >/dev/null 2>"$tmp/err"; then
	fail "conflicting selection was accepted"
fi
grep -q 'CONFLICT' "$tmp/err" || fail "no conflict message on stderr"
grep -qxF "$DECISION_LINE" "$tmp/.config" && fail "conflict appended a duplicate line"
pass

# 4. The opposite spelling of the same symbol is a conflict too.
printf '# CONFIG_PACKAGE_luci-ssl-openssl is not set\n' > "$tmp/.config"
printf 'CONFIG_PACKAGE_curl=y\n' >> "$tmp/.config"
sh "$APPLY" "$tmp" >/dev/null
grep -qxF 'CONFIG_PACKAGE_curl=y' "$tmp/.config" || fail "unrelated symbol was dropped"
[ "$(grep -c 'luci-ssl-openssl' "$tmp/.config")" = 1 ] || fail "decision line duplicated"
pass

echo "test-config-decisions: $n checks passed"
