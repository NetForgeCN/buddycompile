#!/usr/bin/env python3
"""Vendor the four prebuilt airplay2 apk artifacts from the
NetForgeCN/luci-app-airplay2 release into this repository and pin them by SHA-256.
The current upstream release is built with SDK 25.12.6 and declares support for
OpenWrt 25.12.x; no 25.12.7-specific assets are published (checked 2026-12-21).

Everything here mirrors pin-daeuniverse.py on purpose: GitHub release assets
are MUTABLE (an upstream can delete and re-upload a file under the same name),
so the bytes are stored in this repo as immutable git objects and prepare.sh
copies them into OpenWrt's dl/. No build step ever contacts the upstream.
Only this script -- run manually or by the scheduled Refresh pins workflow --
talks to the release, so a refresh stays atomic and reproducible.

The four assets are repacked, not compiled: the payload is byte-identical to
what the upstream SDK produced. No cross toolchain, ffmpeg or audio build tools
are installed or invoked here.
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

# Every current asset ends in "-openwrt-25.12.6.apk" (built with SDK 25.12.6,
# declared valid for the 25.12.x branch) so a single suffix describes the
# target release. Arch-specific cores carry the x86_64 marker (the only arch
# this kit builds); LuCI frontends are arch-independent. The i18n name is fixed
# by the upstream CI (no version stamp) so two arch builds cannot produce two
# different files. When upstream publishes 25.12.7-specific assets, bump both
# the regexes here and pins/airplay2.mk via `python3 scripts/pin-airplay2.py`.
PATTERNS = {
    "LUCI": re.compile(r"^luci-app-airplay2-([0-9]+(?:\.[0-9]+)*)-r[0-9]+-openwrt-25\.12\.6\.apk$"),
    "I18N": re.compile(r"^luci-i18n-airplay2-zh-cn-openwrt-25\.12\.6\.apk$"),
    "AIRPLAY2": re.compile(r"^airplay2-([0-9]+(?:\.[0-9]+)*)-r[0-9]+_x86_64-openwrt-25\.12\.6\.apk$"),
    "NQPTP": re.compile(r"^nqptp-([0-9]+(?:\.[0-9]+)*)-r[0-9]+_x86_64-openwrt-25\.12\.6\.apk$"),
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
    """Order matching assets by numeric version, never lexically."""
    m = PATTERNS[key].match(name)
    if not m:
        return ()
    if key == "I18N":
        return (0,)
    return (1, tuple(int(x) for x in re.findall(r"\d+", m.group(1))))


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
