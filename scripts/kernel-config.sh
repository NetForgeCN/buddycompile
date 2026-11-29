#!/bin/sh
# Apply buddycompile's fixed kernel config fragments to an OpenWrt tree.
#
# This is the non-interactive kernel oldconfig mechanism: every visible new
# symbol is written explicitly before target/linux regenerates its .config,
# so `make` never stops to ask about a newly introduced kernel option.
#
# Fixed options (kept in sync with NetForgeCN/openwrt-suite diy/02):
#   CONFIG_NETKIT=y                         netkit for dae / airplay2
#   # CONFIG_X86_NATIVE_CPU is not set      no -march=native, GOAMD64=v3 parity
#   # CONFIG_X86_SGX is not set             i7-4600U has no SGX
#
# Usage:
#   kernel-config.sh <openwrt-dir>
#
# Environment:
#   TARGET_SUBDIR   target/linux subdirectory (default: x86)
#   KERNEL_CONFIG   explicit config fragment path, relative to the build tree
#
# Output:
#   <openwrt-dir>/.buddy-diy-state.env   KERNEL_CHANGED=0|1 (overwritten)
set -eu

OWRT_DIR=${1:-$PWD}
OWRT_DIR=$(cd "$OWRT_DIR" && pwd)
TARGET_SUBDIR=${TARGET_SUBDIR:-x86}
KERNEL_CONFIG=${KERNEL_CONFIG:-}
STATE_FILE="$OWRT_DIR/.buddy-diy-state.env"

die() { echo "[kernel-config] $*" >&2; exit 1; }

case "$TARGET_SUBDIR" in
	[A-Za-z0-9]*) ;;
	*) die "TARGET_SUBDIR must start with an alphanumeric character: $TARGET_SUBDIR" ;;
esac
case "$TARGET_SUBDIR" in
	*[!A-Za-z0-9_-]*) die "illegal TARGET_SUBDIR: $TARGET_SUBDIR" ;;
esac

case "$KERNEL_CONFIG" in
	'') ;;
	/*|*'..'*|*'\'*|*'|'*|*';'*|*'&'*|*'$'*|*'`'*)
		die "KERNEL_CONFIG must be a relative path inside the build tree" ;;
esac

cd "$OWRT_DIR"

detect_kernel_config() {
	dir="target/linux/$TARGET_SUBDIR"
	[ -d "$dir" ] || die "no kernel config directory: $dir"
	best=
	best_score=-1
	for f in "$dir"/config-*; do
		[ -f "$f" ] || continue
		ver=${f##*config-}
		case "$ver" in
			''|*[!0-9.]*) continue ;;
		esac
		major=${ver%%.*}
		case "$ver" in
			*.*) minor=${ver#*.}; minor=${minor%%.*} ;;
			*)   minor=0 ;;
		esac
		score=$((major * 1000 + minor))
		if [ "$score" -gt "$best_score" ]; then
			best_score=$score
			best=$f
		fi
	done
	[ -n "$best" ] || die "no config-<version> found under $dir"
	printf '%s\n' "$best"
}

[ -n "$KERNEL_CONFIG" ] || KERNEL_CONFIG=$(detect_kernel_config)
[ -f "$KERNEL_CONFIG" ] || die "kernel config missing: $KERNEL_CONFIG"
[ ! -L "$KERNEL_CONFIG" ] || die "refusing symlinked kernel config: $KERNEL_CONFIG"

echo "[kernel-config] file: $KERNEL_CONFIG"

# key|exact line — POSIX sh: use positional parameters instead of arrays.
set -- \
	"NETKIT|CONFIG_NETKIT=y" \
	"X86_NATIVE_CPU|# CONFIG_X86_NATIVE_CPU is not set" \
	"X86_SGX|# CONFIG_X86_SGX is not set"

KERNEL_CHANGED=0
for item in "$@"; do
	key=${item%%|*}
	value=${item#*|}
	count=$(grep -cE "^(CONFIG_${key}=|# CONFIG_${key} is not set\$)" "$KERNEL_CONFIG" || true)
	if [ "$count" = "1" ] && grep -qxF -- "$value" "$KERNEL_CONFIG"; then
		echo "[kernel-config] unchanged: $key"
		continue
	fi
	tmp=$(mktemp "${TMPDIR:-/tmp}/buddy-kernel-config.XXXXXX")
	awk -v key="$key" '
		$0 ~ "^CONFIG_" key "="              { next }
		$0 ~ "^# CONFIG_" key " is not set$" { next }
		{ print }
	' "$KERNEL_CONFIG" > "$tmp"
	printf '%s\n' "$value" >> "$tmp"
	cat "$tmp" > "$KERNEL_CONFIG"
	rm -f "$tmp"
	echo "[kernel-config] written: $value"
	KERNEL_CHANGED=1
done

echo "[kernel-config] verification:"
for item in "$@"; do
	key=${item%%|*}
	value=${item#*|}
	hits=$(grep -cxF -- "$value" "$KERNEL_CONFIG" || true)
	[ "$hits" = "1" ] || die "verify failed for $key (hits=$hits): $value"
	grep -nxF -- "$value" "$KERNEL_CONFIG" | sed 's/^/    /'
done

[ ! -L "$STATE_FILE" ] || die "state file is a symlink: $STATE_FILE"
printf 'KERNEL_CHANGED=%s\n' "$KERNEL_CHANGED" > "$STATE_FILE"
echo "[kernel-config] done: $STATE_FILE KERNEL_CHANGED=$KERNEL_CHANGED"
