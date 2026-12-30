#!/usr/bin/env python3
"""Resolve the four official QiuSimons/luci-app-daeuniverse 25.12.7 x86_64
apk assets into immutable release URL + SHA-256 pins.

Only this refresh script (manual or the daily "Refresh pins" workflow) queries
the upstream release. Downloads go into the gitignored local vendor/ cache,
pin files are published atomically via lib_atomic.Stage, and build steps use
only the pins: fetch-vendor.sh downloads missing cache entries by fixed URL
and verifies SHA-256, then prepare.sh seeds OpenWrt's dl/. No build step ever
resolves `latest`.

The release tag is checked against the honk/dae assets before commit, so a
mismatched tag never pairs with new pins. No Rust/zig/Go/BPF toolchain is
needed: OpenWrt's host apk-tools only unpacks the apk container.
"""
from __future__ import annotations

import hashlib
import json
import os
import pathlib
import re
import sys
import urllib.request

sys.path.insert(0, str(pathlib.Path(__file__).resolve().parent))
from lib_atomic import Stage  # noqa: E402  (local helper module)

REPO = "QiuSimons/luci-app-daeuniverse"
ROOT = pathlib.Path(__file__).resolve().parent.parent
VENDOR = ROOT / "vendor" / "daeuniverse"
OUTS = (ROOT / "pins" / "daeuniverse.mk", ROOT / "package" / "daeuniverse" / "pins.mk")
UA = {"User-Agent": "buddycompile-pin/1.0", "Accept": "application/vnd.github+json"}
MAX = 64 * 1024 * 1024
PATTERNS = {
    "LUCI": re.compile(r"^luci-app-daeuniverse-(.+)-openwrt-25\.12\.7\.apk$"),
    "I18N": re.compile(r"^luci-i18n-daeuniverse-zh-cn-(.+)-openwrt-25\.12\.7\.apk$"),
    "HONK": re.compile(r"^honk-(\d{4}\.\d{2}\.\d{2})\.([0-9a-f]+)-r(\d+)-x86_64-openwrt-25\.12\.7\.apk$"),
    "DAE": re.compile(r"^dae-(\d{4}\.\d{2}\.\d{2})\.([0-9a-f]+)-r(\d+)-x86_64-openwrt-25\.12\.7\.apk$"),
}


class _ApiAuthRedirect(urllib.request.HTTPRedirectHandler):
    """Drop Authorization on cross-host redirects.

    The other two pin scripts already do this. urlopen's default opener
    forwards request headers on redirect, so a release asset redirect to
    objects.githubusercontent.com would otherwise carry this repo's token.
    """

    def redirect_request(self, req, fp, code, msg, headers, newurl):
        new = super().redirect_request(req, fp, code, msg, headers, newurl)
        if new is not None and not newurl.startswith("https://api.github.com/"):
            new.headers.pop("Authorization", None)
            new.unredirected_hdrs.pop("Authorization", None)
        return new


_OPENER = urllib.request.build_opener(_ApiAuthRedirect())


def fetch(url: str, *, auth: bool = False) -> bytes:
    headers = dict(UA)
    if auth and os.environ.get("GITHUB_TOKEN"):
        headers["Authorization"] = f"Bearer {os.environ['GITHUB_TOKEN']}"
    req = urllib.request.Request(url, headers=headers)
    with _OPENER.open(req, timeout=180) as resp:
        data = resp.read(MAX + 1)
    if len(data) > MAX:
        raise RuntimeError(f"response too large: {url}")
    return data


def semantic_key(key: str, name: str) -> tuple:
    """Order asset names by version/date, never lexically.

    Lexical sort misorders numeric segments (``-r10`` before ``-r2``); compare
    date, release number and hash components instead.
    """
    m = PATTERNS[key].match(name)
    if not m:
        return ()
    if key in ("HONK", "DAE"):
        # groups: (YYYY.MM.DD, short hash, rN). Release number is the
        # authoritative build sequence; the hash only breaks ties.
        return (m.group(1), int(m.group(3)), m.group(2))
    # LUCI "2.0.0-r2" / I18N "26.332.28733.2c55e81": compare numeric runs.
    return tuple(int(x) for x in re.findall(r"\d+", m.group(1)))


def check_tag_consistency(tag: str, found: dict[str, tuple[str, str, str]]) -> None:
    """Refuse to publish pins when DAEU_TAG describes different bytes.

    The release tag embeds the honk/dae date+hash. If the asset we vendored
    disagrees with that declaration, provenance is wrong -- fail loudly
    instead of shipping a tag that lies about the binaries.
    """
    for key in ("HONK", "DAE"):
        m = re.search(
            rf"{key.lower()}_(\d{{4}}\.\d{{2}}\.\d{{2}})_([0-9a-f]+)", tag, re.I
        )
        if not m:
            # Used to `continue`, which silently disabled the whole guard the
            # moment upstream renamed its tag. A provenance claim we cannot
            # check must fail the refresh, not be published as DAEU_TAG.
            raise RuntimeError(
                f"{key}: release tag {tag!r} has no {key.lower()}_<date>_<hash> "
                "component; refusing to publish unverifiable provenance"
            )
        asset = found[key][0]
        am = PATTERNS[key].match(asset)
        if am.group(1) != m.group(1) or not am.group(2).startswith(m.group(2)[:7]):
            raise RuntimeError(
                f"{key}: asset {asset} disagrees with release tag {tag}"
            )


def main() -> int:
    rel = json.loads(fetch(f"https://api.github.com/repos/{REPO}/releases/latest", auth=True))
    tag = rel["tag_name"]
    assets = {a["name"]: a["browser_download_url"] for a in rel["assets"]}

    with Stage(ROOT) as stage:
        found: dict[str, tuple[str, str, str]] = {}
        for key, pattern in PATTERNS.items():
            matches = [n for n in assets if pattern.match(n)]
            if not matches:
                raise RuntimeError(f"{key}: no matching asset found in release {tag}")
            # Always take the newest matching variant by semantic order.
            name = sorted(matches, key=lambda n: semantic_key(key, n))[-1]
            m = pattern.match(name)
            if key in ("HONK", "DAE"):
                # apk (apk-tools 3.x) versions must be dot-separated NUMERIC
                # segments followed by exactly one -rN. A git hash ("57f67ba"),
                # a '~', or a second -rN (OpenWrt appends PKG_RELEASE itself)
                # makes apk mkpkg reject the version as invalid. Keep ONLY the
                # numeric date; the full hash + release stay in the asset name
                # (DAEU_ASSET_*) and provenance comment for traceability.
                version = m.group(1)
            else:
                # e.g. "2.0.0-r1" or "26.331.43691.d42df6a". Drop a trailing
                # "-rN" (OpenWrt appends PKG_RELEASE) and non-numeric dot
                # segments (apk requires numeric-only version segments).
                raw = m.group(1)
                core = re.sub(r"-r\d+$", "", raw)
                numeric = [seg for seg in core.split(".") if seg.isdigit()]
                version = ".".join(numeric) or "0"

            blob = fetch(assets[name])
            digest = hashlib.sha256(blob).hexdigest()
            # Staged, not written: a later failure must not leave this binary
            # on disk while the pin file still describes the previous one.
            stage.write_file(VENDOR / name, blob)
            found[key] = (name, version, digest)
            print(f"{key}: {name} {digest[:12]} (staged)")

        # Provenance guard: tag must describe the assets we just downloaded.
        # Runs before commit, so a lying tag aborts with zero changes on disk.
        check_tag_consistency(tag, found)

        lines = [
            "# Generated by scripts/pin-daeuniverse.py -- DO NOT EDIT BY HAND",
            "# Assets are pinned to this immutable release URL plus SHA-256.",
            "# fetch-vendor.sh caches them locally in vendor/daeuniverse/ (gitignored);",
            "# prepare.sh seeds OpenWrt's dl/ from that cache. No `latest` at build time.",
            f"DAEU_TAG:={tag}",
            f"DAEU_UPSTREAM_BASE:=https://github.com/{REPO}/releases/download/{tag}/",
        ]
        for key in ("LUCI", "I18N", "HONK", "DAE"):
            name, version, digest = found[key]
            lines += [
                f"DAEU_ASSET_{key}:={name}",
                f"DAEU_VERSION_{key}:={version}",
                f"DAEU_HASH_{key}:={digest}",
            ]
        content = "\n".join(lines) + "\n"
        for out in OUTS:
            stage.write_file(out, content.encode("utf-8"))
        stage.commit()

    # After committing the new pins, prune cache entries that are no longer
    # pinned so prepare.sh only seeds dl/ with current assets. Pruning stays
    # outside the transaction: a stale extra file is harmless, an over-eager
    # delete is not.
    keep = {name for name, _, _ in found.values()}
    for path in VENDOR.glob("*.apk"):
        if path.name not in keep:
            path.unlink()
            print(f"{path.name}: removed stale vendored asset")
    print(f"published {tag}: {len(found)} asset(s) + {len(OUTS)} pin file(s)")
    return 0


if __name__ == "__main__":
    try:
        sys.exit(main())
    except Exception as exc:
        print(f"pin-daeuniverse: {exc}", file=sys.stderr)
        sys.exit(1)
