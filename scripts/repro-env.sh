#!/bin/sh
# Print the reproducible-build environment as KEY=VALUE lines.
#
# This is the executable half of scripts/lib-repro.sh, split out so the library
# can stay a pure function collection: sourcing a script inherits the caller's
# $0, and zsh rewrites $0 to the sourced file, which made every in-file
# "am I executed or sourced?" check wrong in one shell or the other.
#
# CI usage:
#   sh scripts/repro-env.sh >> "$GITHUB_ENV"
set -eu
KIT_DIR=$(cd "$(dirname "$0")/.." && pwd)
# shellcheck source=scripts/lib-repro.sh
. "$KIT_DIR/scripts/lib-repro.sh"
epoch=$(repro_epoch) || exit 1
printf 'SOURCE_DATE_EPOCH=%s\n' "$epoch"
printf 'GZIP=%s\n' "${GZIP:--n}"
