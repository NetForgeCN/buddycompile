#!/usr/bin/env python3
"""Vendor the four official QiuSimons/luci-app-daeuniverse 25.12.7 x86_64
apk artifacts into this repository and pin them by SHA-256.

Why vendor instead of pinning the upstream release URL:
  GitHub release assets are MUTABLE -- the upstream can delete and re-upload
  a file under the same tag/name, changing its bytes (this actually happened
  on 2026-11-27). A URL + hash pin then breaks on the next build for reasons
  outside our control. By storing the bytes in this repo (a git commit is
  immutable) and having prepare.sh copy them into OpenWrt's dl/ directory,
  builds become fully offline and reproducible.

The upstream release is only consulted by this script, which is run manually
(or by the scheduled pin workflow) to refresh the vendored copies. No build
step ever contacts the upstream release.

Nothing is published until every asset has been downloaded and the release tag
has been checked against them: the bytes and both pin files go through
lib_atomic.Stage, which renames them into place only after all four downloads
succeed. A 429 on the last asset therefore leaves the previous pins intact
instead of pairing a new binary with an old hash.

No Rust / zig / Go / BPF toolchain is ever installed or invoked: the apk is
only unpacked as a container by OpenWrt's host apk-tools.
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

    Lexical sort is wrong for version segments (``...-r10`` sorts *before*
    ``...-r2``) and cannot be trusted for the mixed date/hash names. Pick the
    newest asset by its numeric/date components instead, so a new upstream
    build is actually adopted (the old "keep previous if still present"
    rule pinned forever once a release accumulated more than one variant).
    """
    m = PATTERNS[key].match(name)
    if not m:
        return ()
    if key in ("HONK", "DAE"):
        # groups: (YYYY.MM.DD, short hash, rN). The release NUMBER is the
        # authoritative build sequence; the hash is only a tie-breaker. Putting
        # the hash second (old behaviour) let a lexically larger hash beat a
        # newer -rN built on the same day.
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

    # Only after the new pins are in place: drop vendored apks that are no
    # longer pinned. Without this, every upstream release leaves the previous
    # 4 binaries behind (~28 MB each round), and prepare.sh copies all of them
    # into dl/, cluttering the build tree. Deleting is deliberately NOT part
    # of the transaction -- a stale extra file is harmless, an over-eager
    # delete is not. Only touch files that look like our apk assets.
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
