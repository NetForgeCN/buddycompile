#!/usr/bin/env python3
"""Sync every vendored SOURCE package from its upstream repo.

Scope (source snapshots only):
  nexttrace, oxidns, lucky, hevsocks5.
NOT covered: daeuniverse (vendored release apks -> pin-daeuniverse.py),
geodata (release rules -> pin-geodata.py), and pulse (self-hosted snapshot in
this repository -- see package/luci-app-pulse/ and README).

Each source below records the upstream repo, branch, and an explicit mapping
of upstream subdirectories to local package/ paths. The pinned commit is read
from manifest/upstream.lock; this script queries the upstream branch HEAD and,
when it moved, replaces the local snapshot and rewrites the manifest. It is
idempotent: when HEAD equals the pin, nothing changes.

Run manually on a machine with network, or via the daily "Refresh pins"
workflow. Build steps never contact upstream -- they only copy the committed
snapshot into the OpenWrt tree (prepare.sh).

Usage:
  python3 scripts/pin-sources.py             # sync all sources that moved
  python3 scripts/pin-sources.py --check     # only report, exit 1 if any moved
  python3 scripts/pin-sources.py --only NAME # sync just one source (by name)
"""
from __future__ import annotations

import io
import json
import os
import pathlib
import re
import sys
import tarfile
import urllib.request

sys.path.insert(0, str(pathlib.Path(__file__).resolve().parent))
from lib_atomic import Stage  # noqa: E402  (local helper module)

ROOT = pathlib.Path(__file__).resolve().parent.parent
MANIFEST = ROOT / "manifest" / "upstream.lock"
MAX = 64 * 1024 * 1024
UA = {"User-Agent": "buddycompile-pin/2.0", "Accept": "application/vnd.github+json"}
# The token is attached per-request in fetch(auth=True), only to api.github.com,
# and stripped on cross-host redirects (see _ApiAuthRedirect). Never put it in
# the global UA: the tarball request must not carry it.

# name -> (repo, branch, [(upstream subdir, local dir), ...], extra top-level names to skip)
SOURCES: dict[str, tuple[str, str, list[tuple[str, str]], set[str]]] = {
    "nexttrace": (
        "haohaoget/luci-app-open_nexttrace", "main",
        [("luci-app-open_nexttrace", "package/nexttrace/luci-app-open_nexttrace"),
         ("open-nexttrace-core", "package/nexttrace/open-nexttrace-core")],
        set(),
    ),
    "oxidns": (
        "NetForgeCN/luci-app-oxidns", "main",
        [("", "package/oxidns")],
        set(),
    ),
    "lucky": (
        "NetForgeCN/luci-app-lucky", "main",
        [("", "package/luci-app-lucky")],
        set(),
    ),
    "hevsocks5": (
        "NetForgeCN/luci-app-hevsocks5", "main",
        [("", "package/hevsocks5")],
        set(),
    ),
}
# Names skipped at every level for all sources (CI metadata / git internals).
ALWAYS_SKIP = {".git", ".github"}


class _ApiAuthRedirect(urllib.request.HTTPRedirectHandler):
    """Drop Authorization on cross-host redirects.

    GitHub's tarball endpoint redirects api.github.com -> codeload.github.com.
    urllib forwards request headers on redirect, which would leak the Bearer
    token to a different host. Strip it unless the redirect stays on the API.
    """

    def redirect_request(self, req, fp, code, msg, headers, newurl):
        new = super().redirect_request(req, fp, code, msg, headers, newurl)
        if new is not None and not newurl.startswith("https://api.github.com/"):
            new.headers.pop("Authorization", None)
            new.unredirected_hdrs.pop("Authorization", None)
        return new


_OPENER = urllib.request.build_opener(_ApiAuthRedirect())


def fetch(url: str, *, binary: bool = False, auth: bool = False):
    # Only attach the token to API calls, never to tarball/codeload URLs.
    headers = dict(UA)
    if auth and os.environ.get("GITHUB_TOKEN"):
        headers["Authorization"] = f"Bearer {os.environ['GITHUB_TOKEN']}"
    else:
        headers.pop("Authorization", None)
    req = urllib.request.Request(url, headers=headers)
    with _OPENER.open(req, timeout=180) as resp:
        data = resp.read(MAX + 1)
    if len(data) > MAX:
        raise RuntimeError(f"response too large: {url}")
    return data if binary else json.loads(data)


def manifest_text() -> str:
    return MANIFEST.read_text(encoding="utf-8")


def pinned_commit(repo: str, text: str) -> str:
    m = re.search(rf"<-\s+{re.escape(repo)}@([0-9a-f]{{40}})", text)
    if not m:
        raise RuntimeError(f"no manifest entry for {repo}")
    return m.group(1)


def branch_head(repo: str, branch: str) -> str:
    # The value is written into manifest/upstream.lock AND interpolated into a
    # tarball URL, so an unexpected/odd API response would otherwise poison
    # both. lib-pins.sh validates the OpenWrt pin; do the same here.
    sha = fetch(f"https://api.github.com/repos/{repo}/commits/{branch}", auth=True)["sha"]
    if not isinstance(sha, str) or not re.fullmatch(r"[0-9a-f]{40}", sha):
        raise RuntimeError(f"{repo}@{branch}: unexpected commit sha {sha!r}")
    return sha


def extract_subtree(tarball: bytes, subdir: str, skip: set[str], into: pathlib.Path) -> int:
    """Extract one upstream subtree into ``into``. Returns the file count.

    ``into`` is created by the caller inside the Stage, i.e. on the same
    filesystem as package/. Staging under /tmp instead (the previous behaviour)
    made publication a cross-device copy-then-delete: not atomic, and slow for
    packages that carry binaries.
    """
    tf = tarfile.open(fileobj=io.BytesIO(tarball), mode="r:gz")
    members = tf.getmembers()
    tops = {
        m.name.split("/", 1)[0]
        for m in members
        if m.name and not m.name.startswith("/") and "/" in m.name
    }
    if len(tops) != 1:
        raise RuntimeError(f"unexpected tarball layout: {sorted(tops)[:5]}")
    prefix = tops.pop() + "/"
    if subdir:
        prefix += subdir.rstrip("/") + "/"

    staging_root = into.resolve()
    count = 0
    for m in members:
        if not m.name.startswith(prefix):
            continue
        rel = m.name[len(prefix):]
        if not rel:
            continue
        # Reject absolute members outright: PurePosixPath('/etc/x').parts
        # starts with '/', and joinpath would then escape the staging dir.
        if rel.startswith("/"):
            raise RuntimeError(f"unsafe absolute tar member: {m.name!r}")
        parts = pathlib.PurePosixPath(rel).parts
        if ".." in parts or any(p in skip for p in parts):
            continue
        # Refuse symlinks/hardlinks/devices: only regular files and dirs are
        # part of a source snapshot, and links are the classic tar escape.
        if not (m.isdir() or m.isfile()):
            raise RuntimeError(f"unsupported tar member type: {m.name!r}")
        target = into.joinpath(*parts)
        # Final guard: resolved path must stay under staging even after any
        # platform-specific normalisation.
        if not target.resolve().is_relative_to(staging_root):
            raise RuntimeError(f"tar member escapes staging: {m.name!r}")
        if m.isdir():
            target.mkdir(parents=True, exist_ok=True)
        else:
            src = tf.extractfile(m)
            if src is None:
                continue
            target.parent.mkdir(parents=True, exist_ok=True)
            target.write_bytes(src.read())
            if m.mode & 0o111:
                target.chmod(m.mode & 0o777)
            count += 1
    tf.close()
    return count


def sync_one(name: str, *, check: bool, text: str, stage: Stage) -> tuple[str, str]:
    """Bring one source up to date. Returns (message, manifest text after).

    Nothing is written to the repository here. Package trees go into ``stage``
    and the rewritten manifest text is handed back, so main() can publish every
    source in a single transaction: if source #4 fails, aborting the stage
    leaves sources #1..#3 untouched instead of half-applied.
    """
    repo, branch, maps, extra_skip = SOURCES[name]
    old = pinned_commit(repo, text)
    head = branch_head(repo, branch)
    if old == head:
        return f"SAME    {repo} @ {old[:12]}", text
    if check:
        return f"MOVED   {repo} {old[:12]} -> {head[:12]}", text

    tarball = fetch(f"https://api.github.com/repos/{repo}/tarball/{head}", binary=True)
    my_skip = ALWAYS_SKIP | extra_skip
    for upstream_sub, local_rel in maps:
        staging = stage.new_dir(name)
        count = extract_subtree(tarball, upstream_sub, my_skip, staging)
        if not count:
            raise RuntimeError(f"{name}: no files extracted for {upstream_sub!r}")
        stage.publish_dir(staging, ROOT / local_rel)
    new_text, n = re.subn(
        rf"(<-\s+{re.escape(repo)}@)[0-9a-f]{{40}}",
        lambda m: m.group(1) + head,
        text,
    )
    if n < 1:
        raise RuntimeError(f"failed to rewrite manifest for {repo}")
    return (
        f"UPDATED {repo} {old[:12]} -> {head[:12]} ({len(maps)} path group(s))",
        new_text,
    )


def main() -> int:
    check = "--check" in sys.argv[1:]
    only: str | None = None
    if "--only" in sys.argv[1:]:
        i = sys.argv.index("--only")
        if i + 1 >= len(sys.argv):
            raise RuntimeError("--only needs a source name")
        only = sys.argv[i + 1]
        if only not in SOURCES:
            raise RuntimeError(f"unknown source {only!r}; choose from {sorted(SOURCES)}")

    names = [only] if only else sorted(SOURCES)
    text = manifest_text()
    moved = 0
    with Stage(ROOT) as stage:
        for name in names:
            msg, text = sync_one(name, check=check, text=text, stage=stage)
            print(msg)
            if msg.startswith(("MOVED", "UPDATED")):
                moved += 1
        if not check and moved:
            # One manifest write for the whole run, published after every
            # package tree is in place: a reader that sees the new pin also
            # sees the matching snapshots.
            stage.write_file(MANIFEST, text.encode("utf-8"))
            stage.commit()
    if check and moved:
        print(f"pin-sources: {moved} source(s) behind upstream")
        return 1
    return 0


if __name__ == "__main__":
    try:
        sys.exit(main())
    except Exception as exc:
        print(f"pin-sources: {exc}", file=sys.stderr)
        sys.exit(1)
