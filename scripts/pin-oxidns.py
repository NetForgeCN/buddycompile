#!/usr/bin/env python3
"""Sync the vendored oxidns source snapshot from NetForgeCN/luci-app-oxidns.

oxidns is vendored as SOURCE (unlike daeuniverse's vendored apks): the whole
upstream tree is committed under package/oxidns/, and manifest/upstream.lock
records exactly which upstream commit it came from. No build step contacts
upstream -- prepare.sh just copies the committed snapshot into the OpenWrt
tree. This script is the only place that reads upstream, and it is meant to be
run manually or by the scheduled "Refresh pins" workflow.

Only the upstream main HEAD is followed. If it equals the manifest commit the
script is a no-op apart from re-writing identical files (git sees no diff).
CI-only files (.github/) are skipped; everything else is mirrored exactly,
including the executable bit on scripts.
"""
from __future__ import annotations

import io
import json
import pathlib
import re
import shutil
import sys
import tarfile
import urllib.request

REPO = "NetForgeCN/luci-app-oxidns"
ROOT = pathlib.Path(__file__).resolve().parent.parent
PKG = ROOT / "package" / "oxidns"
MANIFEST = ROOT / "manifest" / "upstream.lock"
UA = {"User-Agent": "buddycompile-pin/1.0", "Accept": "application/vnd.github+json"}
MAX = 64 * 1024 * 1024
SKIP_TOP = {".github"}
MANIFEST_RE = re.compile(r"^(package/oxidns <- \S+@)([0-9a-f]{40})(\s.*)$", re.M)


def fetch(url: str, *, binary: bool = False):
    req = urllib.request.Request(url, headers=UA)
    with urllib.request.urlopen(req, timeout=180) as resp:
        data = resp.read(MAX + 1)
    if len(data) > MAX:
        raise RuntimeError(f"response too large: {url}")
    return data if binary else json.loads(data)


def manifest_commit() -> str:
    m = MANIFEST_RE.search(MANIFEST.read_text(encoding="utf-8"))
    if not m:
        raise RuntimeError("oxidns entry missing/malformed in manifest/upstream.lock")
    return m.group(2)


def set_manifest_commit(old: str, new: str) -> None:
    text = MANIFEST.read_text(encoding="utf-8")
    updated, n = MANIFEST_RE.subn(lambda m: m.group(1) + new + m.group(3), text)
    if n != 1:
        raise RuntimeError(f"expected exactly one oxidns manifest entry, found {n}")
    MANIFEST.write_text(updated, encoding="utf-8")


def unpack_snapshot(tarball: bytes, dest: pathlib.Path) -> tuple[int, pathlib.Path]:
    """Extract GitHub tarball into a staging dir next to dest. Returns file count."""
    tf = tarfile.open(fileobj=io.BytesIO(tarball), mode="r:gz")
    members = tf.getmembers()
    tops = {
        m.name.split("/", 1)[0]
        for m in members
        if m.name and not m.name.startswith("/") and "/" in m.name
    }
    if len(tops) != 1:
        raise RuntimeError(f"unexpected tarball layout: {sorted(tops)[:5]}")

    top = tops.pop() + "/"
    staging = dest.with_name(dest.name + ".new")
    if staging.exists():
        shutil.rmtree(staging)
    staging.mkdir(parents=True)

    count = 0
    for m in members:
        if not m.name.startswith(top):
            continue
        rel = m.name[len(top):]
        if not rel or rel.split("/", 1)[0] in SKIP_TOP:
            continue
        parts = pathlib.PurePosixPath(rel).parts
        if ".." in parts or rel.startswith("/"):
            continue
        target = staging.joinpath(*parts)
        if m.isdir():
            target.mkdir(parents=True, exist_ok=True)
        elif m.isfile():
            src = tf.extractfile(m)
            if src is None:
                continue
            target.parent.mkdir(parents=True, exist_ok=True)
            target.write_bytes(src.read())
            if m.mode & 0o111:
                target.chmod(m.mode & 0o777)
            count += 1
    return count, staging


def main() -> int:
    head = fetch(f"https://api.github.com/repos/{REPO}/commits/main")["sha"]
    pinned = manifest_commit()
    print(f"oxidns: pinned={pinned[:12]} upstream={head[:12]}")

    tarball = fetch(f"https://api.github.com/repos/{REPO}/tarball/{head}", binary=True)
    count, staging = unpack_snapshot(tarball, PKG)
    if not count:
        raise RuntimeError("no files extracted from upstream tarball")

    if PKG.exists():
        shutil.rmtree(PKG)
    staging.rename(PKG)
    set_manifest_commit(pinned, head)
    print(f"oxidns: synced {count} files from {head[:12]}")
    print(f"oxidns: manifest {pinned[:12]} -> {head[:12]}")
    return 0


if __name__ == "__main__":
    try:
        sys.exit(main())
    except Exception as exc:
        print(f"pin-oxidns: {exc}", file=sys.stderr)
        sys.exit(1)
