#!/usr/bin/env python3
"""Resolve NetForgeCN/v2ray-rules-dat latest release into a pinned Makefile.

The build itself never asks the network for "latest". This script does,
once a day in CI (or manually), and writes pins/rules-dat.mk with an
immutable tag plus the SHA-256 values taken from the release's .sha256sum
assets. A release rotating mid-build therefore cannot change the data.

The .dat payloads are downloaded and hashed here too. Trusting the checksum
asset without checking the bytes it describes would publish a pin that only
fails later, on somebody else's `make download`.

The same transaction also records the geo provenance in OxiDNS's pin manifest
(package/oxidns/root/usr/share/oxidns/runtime-pins.json). The image installs
this exact geoip.dat/geosite.dat through v2ray-geodata, and the LuCI page uses
the pinned tag/digests as its stable default/restore values, so the firmware can
state which release it carries. The update channel itself follows the newest
published release and verifies that release asset's own digest; the manifest
entry is provenance, not the update target. pin-sources.py replaces the whole
package/oxidns tree, so this script (which runs after it, both in `make pin`
and in the daily workflow) owns the synchronisation.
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

REPO = "NetForgeCN/v2ray-rules-dat"
ROOT = pathlib.Path(__file__).resolve().parent.parent
OUTS = (ROOT / "pins" / "rules-dat.mk", ROOT / "package" / "net" / "v2ray-geodata" / "pins.mk")
RUNTIME_PINS = ROOT / "package" / "oxidns" / "root" / "usr" / "share" / "oxidns" / "runtime-pins.json"
UA = {"User-Agent": "buddycompile-pin/1.0", "Accept": "application/vnd.github+json"}
# geosite.dat is ~36 MB. The checksum assets are tiny; cap them separately so
# a broken endpoint cannot make us buffer a whole data file as "checksum".
MAX = 64 * 1024 * 1024
SUM_MAX = 4096


class _ApiAuthRedirect(urllib.request.HTTPRedirectHandler):
    """Strip Authorization on redirects to non-API hosts (e.g. codeload)."""

    def redirect_request(self, req, fp, code, msg, headers, newurl):
        new = super().redirect_request(req, fp, code, msg, headers, newurl)
        if new is not None and not newurl.startswith("https://api.github.com/"):
            new.headers.pop("Authorization", None)
            new.unredirected_hdrs.pop("Authorization", None)
        return new


_OPENER = urllib.request.build_opener(_ApiAuthRedirect())


def fetch(url: str, *, auth: bool = False, limit: int = MAX) -> bytes:
    headers = dict(UA)
    if auth and os.environ.get("GITHUB_TOKEN"):
        headers["Authorization"] = f"Bearer {os.environ['GITHUB_TOKEN']}"
    req = urllib.request.Request(url, headers=headers)
    with _OPENER.open(req, timeout=180) as resp:
        data = resp.read(limit + 1)
    if len(data) > limit:
        raise RuntimeError(f"response too large: {url}")
    return data


def runtime_pins_payload(path: pathlib.Path, tag: str, hashes: dict[str, str]) -> bytes:
    """Return the OxiDNS pin manifest with its geo provenance aligned to ``tag``.

    Only geoip/geosite are touched: `core` is a different executable with a
    different release cadence, and any extra keys an upstream oxidns snapshot
    adds must survive verbatim. The entries record which release this firmware
    ships; the runtime geo channel resolves the newest release independently.
    A malformed manifest is still an error: the packager must be able to state
    what the image carries.
    """
    doc = json.loads(path.read_text(encoding="utf-8"))
    for name in ("geoip", "geosite"):
        block = doc.get(name)
        if not isinstance(block, dict) or "tag" not in block or "sha256" not in block:
            raise RuntimeError(
                f"runtime-pins.json: missing {name}.tag / {name}.sha256"
            )
        block["tag"] = tag
        block["sha256"] = hashes[name + ".dat"]
    return (json.dumps(doc, ensure_ascii=False, indent=2) + "\n").encode("utf-8")


def main() -> int:
    rel = json.loads(fetch(f"https://api.github.com/repos/{REPO}/releases/latest", auth=True))
    tag = rel.get("tag_name", "")
    if not re.fullmatch(r"\d{12}", tag):
        raise RuntimeError(f"unexpected release tag: {tag!r}")
    base = f"https://github.com/{REPO}/releases/download/{tag}/"
    hashes: dict[str, str] = {}
    for name in ("geoip.dat", "geosite.dat"):
        text = fetch(base + name + ".sha256sum", limit=SUM_MAX).decode("utf-8")
        match = re.match(r"^([0-9a-f]{64})\s+" + re.escape(name) + r"\s*$", text.strip())
        if not match:
            raise RuntimeError(f"bad checksum file for {name}: {text!r}")
        expected = match.group(1)
        blob = fetch(base + name)
        actual = hashlib.sha256(blob).hexdigest()
        if actual != expected:
            raise RuntimeError(
                f"{name}: release checksum says {expected}, bytes hash to {actual}"
            )
        hashes[name] = actual
        print(f"verified {name}: {actual[:12]} ({len(blob)} bytes)")
    content = (
        "# Generated by scripts/pin-geodata.py -- DO NOT EDIT BY HAND\n"
        f"GEO_TAG:={tag}\n"
        f"GEOIP_SHA256:={hashes['geoip.dat']}\n"
        f"GEOSITE_SHA256:={hashes['geosite.dat']}\n"
    )
    # Both pin files and the OxiDNS manifest are published through the same
    # transaction, so every artifact records the same build-time tag/hashes:
    # pins/rules-dat.mk, the vendored package/net/v2ray-geodata/pins.mk, and
    # the provenance entry in package/oxidns/.../runtime-pins.json.
    with Stage(ROOT) as stage:
        for out in OUTS:
            stage.write_file(out, content.encode("utf-8"))
        if RUNTIME_PINS.exists():
            stage.write_file(RUNTIME_PINS, runtime_pins_payload(RUNTIME_PINS, tag, hashes))
        else:
            print("pin-geodata: 本库没有 OxiDNS runtime-pins.json，跳过信任根同步", file=sys.stderr)
        stage.commit()
    print(f"pinned {tag}: geoip={hashes['geoip.dat'][:12]} geosite={hashes['geosite.dat'][:12]}")
    return 0


if __name__ == "__main__":
    try:
        sys.exit(main())
    except Exception as exc:
        print(f"pin-geodata: {exc}", file=sys.stderr)
        sys.exit(1)
