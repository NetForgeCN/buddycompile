#!/bin/sh
# Normalise the file timestamps inside the package staging directory.
#
# OpenWrt normalises rootfs and image timestamps to SOURCE_DATE_EPOCH, but
# `apk mkpkg` records the staging directory's install-rule mtimes verbatim.
# This script adds the same normalisation to the apk branch of
# include/package-pack.mk before `apk mkpkg` reads the directory, so a commit
# always produces byte-identical apks. Idempotent.
#
# Usage:
#   apk-mtime.sh <openwrt-dir>
#
# Output:
#   <openwrt-dir>/.buddy-apk-mtime.state   PATCHED=0|1 (overwritten)
set -eu

OWRT_DIR=${1:-$PWD}
OWRT_DIR=$(cd "$OWRT_DIR" && pwd)
STATE_FILE="$OWRT_DIR/.buddy-apk-mtime.state"

die() { echo "[apk-mtime] 错误：$*" >&2; exit 1; }

cd "$OWRT_DIR"
[ -f include/package-pack.mk ] || die "找不到 include/package-pack.mk"

MARKER="# buddycompile: normalise apk package mtimes"

if grep -qF "$MARKER" include/package-pack.mk; then
	echo "[apk-mtime] 归一化规则已存在，跳过"
	printf 'PATCHED=0\n' > "$STATE_FILE"
	exit 0
fi

# Anchor on the RSTRIP line so the rule does not depend on line numbers.
python3 - include/package-pack.mk <<'PY'
import pathlib
import sys

path = pathlib.Path(sys.argv[1])
text = path.read_text(encoding="utf-8")

anchor = "\t$(RSTRIP) $$(IDIR_$(1))\n"
if anchor not in text:
    raise SystemExit("anchor line not found in include/package-pack.mk")

patch = (
    anchor
    + "\t# buddycompile: normalise apk package mtimes\n"
    + "\t# Match the rootfs normalisation in include/rootfs.mk so apk packages\n"
    + "\t# are byte-identical across rebuilds of the same commit.\n"
    + "\t$(if $(SOURCE_DATE_EPOCH),find $$(IDIR_$(1))/ -mindepth 1 -execdir touch -hcd \"@$(SOURCE_DATE_EPOCH)\" \"{}\" +)\n"
)

path.write_text(text.replace(anchor, patch, 1), encoding="utf-8")
print("[apk-mtime] 已装入 mtime 归一化规则")
PY

grep -qF "$MARKER" include/package-pack.mk || die "归一化规则写入后未找到标记"

printf 'PATCHED=1\n' > "$STATE_FILE"
echo "[apk-mtime] 状态已写入 $STATE_FILE"
