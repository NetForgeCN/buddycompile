#!/bin/sh
# Path helpers shared by scripts that wipe an output directory.
#
# Sourced (never executed). Safe to source more than once.

# canonical_path <path>
# Resolve relative paths against the caller's cwd and fold symlinks/.. in the
# parent, so a path that does not exist yet can still be compared with an
# existing directory.
canonical_path() {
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
