#!/bin/sh
# Normalise the file timestamps inside the package staging directory.
#
# Why this exists
# ---------------
# OpenWrt normalises the timestamps of the files it installs into the rootfs
# (include/rootfs.mk runs `find ... -execdir touch -hcd "@$SOURCE_DATE_EPOCH"`)
# and the image rules do the same for the kernel and the initramfs. The apk
# packages are the one place where it is missing: `apk mkpkg` records the
# mtime of every file in the staging directory verbatim.
#
# The staging directory is populated by the package's own install rules, so
# the mtimes are "whenever this build happened to run that rule". Two builds
# of the same commit therefore produced byte-different apks: the contents
# were identical (every file hashed the same) and only the recorded mtimes
# differed. That breaks the habit of pinning a published package by its
# SHA-256: the same source produced two different checksums.
#
# This script patches the apk branch of include/package-pack.mk so the
# staging directory is normalised the same way the rootfs is, before `apk
# mkpkg` reads it.
#
# The patch is idempotent: running it twice does not apply it twice.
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
	echo "[apk-mtime] 补丁已存在，跳过"
	printf 'PATCHED=0\n' > "$STATE_FILE"
	exit 0
fi

# The normalisation runs right after the staging directory is stripped and
# populated, and before `apk mkpkg` reads it. Anchoring on the RSTRIP line
# keeps the patch independent of the surrounding line numbers.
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
    + "\t# The staging directory is filled by the package's own install rules,\n"
    + "\t# so its mtimes are \"whenever this build ran that rule\". `apk mkpkg`\n"
    + "\t# records them verbatim, which made two builds of the same commit\n"
    + "\t# produce byte-different apks even though every file hashed the same.\n"
    + "\t# The rootfs is already normalised this way (include/rootfs.mk); do\n"
    + "\t# the same for the packages so a published apk can be pinned by its\n"
    + "\t# SHA-256.\n"
    + "\t$(if $(SOURCE_DATE_EPOCH),find $$(IDIR_$(1))/ -mindepth 1 -execdir touch -hcd \"@$(SOURCE_DATE_EPOCH)\" \"{}\" +)\n"
)

path.write_text(text.replace(anchor, patch, 1), encoding="utf-8")
print("[apk-mtime] 已应用 mtime 归一化补丁")
PY

# The patch must survive a re-run of this script and must not break make.
grep -qF "$MARKER" include/package-pack.mk || die "补丁应用后未找到标记"

printf 'PATCHED=1\n' > "$STATE_FILE"
echo "[apk-mtime] 状态已写入 $STATE_FILE"
