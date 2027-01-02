#!/usr/bin/env python3
"""Resolve the four prebuilt airplay2 apk assets from the
NetForgeCN/luci-app-airplay2 release into immutable URL + SHA-256 pins.

The upstream release is built with the OpenWrt SDK and declares support for
OpenWrt 25.12.x. This script mirrors pin-daeuniverse.py: only the refresh step
(manual or the daily "Refresh pins" workflow) queries the release, downloads
into the gitignored vendor/ cache, and publishes pins atomically. Build steps
use fetch-vendor.sh + prepare.sh and never resolve `latest`.

The four assets are repacked, not compiled: their payload is byte-identical to
what the upstream SDK produced.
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

REPO = "NetForgeCN/luci-app-airplay2"
ROOT = pathlib.Path(__file__).resolve().parent.parent
VENDOR = ROOT / "vendor" / "airplay2"
OUTS = (ROOT / "pins" / "airplay2.mk", ROOT / "package" / "airplay2" / "pins.mk")
UA = {"User-Agent": "buddycompile-pin/1.0", "Accept": "application/vnd.github+json"}
MAX = 64 * 1024 * 1024

# Upstream publishes "-openwrt-25.12.6.apk" (stable 25.12.6 SDK) and plain
# ".apk" (SNAPSHOT SDK) assets; both are accepted so a release bump never
# breaks pin resolution, but the 25.12.6 ABI is preferred because this firmware
# tree links against 25.12.6's ffmpeg 6.1.4 shared libraries. Arch-specific
# cores carry the x86_64 marker (the only arch this kit builds); LuCI frontends
# are arch-independent. The i18n name is fixed by the upstream CI (no version
# stamp) so two arch builds cannot produce two different files.
SUFFIX = r"(?:-openwrt-25\.12\.6)?\.apk$"
PATTERNS = {
    "LUCI": re.compile(r"^luci-app-airplay2-([0-9]+(?:\.[0-9]+)*)-r[0-9]+" + SUFFIX),
    "I18N": re.compile(r"^luci-i18n-airplay2-zh-cn" + SUFFIX),
    "AIRPLAY2": re.compile(r"^airplay2-([0-9]+(?:\.[0-9]+)*)-r[0-9]+_x86_64" + SUFFIX),
    "NQPTP": re.compile(r"^nqptp-([0-9]+(?:\.[0-9]+)*)-r[0-9]+_x86_64" + SUFFIX),
}


class _ApiAuthRedirect(urllib.request.HTTPRedirectHandler):
    """Drop Authorization on cross-host redirects.

    urlopen forwards headers on redirect by default; a release asset redirect
    to objects.githubusercontent.com must not carry this repo's token.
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
    """Order matching assets by numeric version, then prefer the 25.12.6 ABI."""
    m = PATTERNS[key].match(name)
    if not m:
        return ()
    # SNAPSHOT-built airplay2 links against newer libavcodec/libavutil SO names
    # than 25.12.6's ffmpeg 6.1.4 and fails OpenWrt's package dependency check.
    # Prefer the stable-SDK asset whenever both flavors are in the release.
    abi = 1 if name.endswith("-openwrt-25.12.6.apk") else 0
    if key == "I18N":
        return (0, abi)
    return (1, tuple(int(x) for x in re.findall(r"\d+", m.group(1))), abi)


def main() -> int:
    rel = json.loads(fetch(f"https://api.github.com/repos/{REPO}/releases/latest", auth=True))
    tag = rel["tag_name"]
    assets = {a["name"]: a["browser_download_url"] for a in rel["assets"]}

    with Stage(ROOT) as stage:
        found: dict[str, tuple[str, str, str]] = {}
        for key, pattern in PATTERNS.items():
            matches = [n for n in assets if pattern.match(n)]
            if not matches:
                raise RuntimeError(f"{key}: no asset matching {pattern.pattern} in release {tag}")
            name = sorted(matches, key=lambda n: semantic_key(key, n))[-1]
            m = pattern.match(name)
            # apk (apk-tools 3.x) requires dot-separated numeric version
            # segments followed by exactly one -rN. The -rN is appended by
            # OpenWrt's PKG_RELEASE, so keep only the numeric version here.
            version = "0" if key == "I18N" else m.group(1)
            blob = fetch(assets[name])
            digest = hashlib.sha256(blob).hexdigest()
            stage.write_file(VENDOR / name, blob)
            found[key] = (name, version, digest)
            print(f"{key}: {name} {digest[:12]} (staged)")

        lines = [
            "# Generated by scripts/pin-airplay2.py -- DO NOT EDIT BY HAND",
            "# Assets are pinned to this immutable release URL plus SHA-256.",
            "# fetch-vendor.sh caches them locally in vendor/airplay2/ (gitignored);",
            "# prepare.sh seeds OpenWrt's dl/ from that cache. No `latest` at build time.",
            f"AIRPLAY2_TAG:={tag}",
            f"AIRPLAY2_UPSTREAM_BASE:=https://github.com/{REPO}/releases/download/{tag}/",
        ]
        for key in ("LUCI", "I18N", "AIRPLAY2", "NQPTP"):
            name, version, digest = found[key]
            lines += [
                f"AIRPLAY2_ASSET_{key}:={name}",
                f"AIRPLAY2_VERSION_{key}:={version}",
                f"AIRPLAY2_HASH_{key}:={digest}",
            ]
        content = "\n".join(lines) + "\n"
        for out in OUTS:
            stage.write_file(out, content.encode("utf-8"))
        stage.commit()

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
        print(f"pin-airplay2: {exc}", file=sys.stderr)
        sys.exit(1)
