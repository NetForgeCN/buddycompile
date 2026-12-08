#!/usr/bin/env python3
"""Behaviour test: the geodata pin and OxiDNS's provenance entry agree.

A static grep cannot prove that a refresh rewrites BOTH the tag and the two
digests, or that it leaves the unrelated `core` pin alone. This drives the real
helper on a fixture, then checks the files actually committed to the repo.
"""
from __future__ import annotations

import importlib.util
import json
import pathlib
import re
import sys
import tempfile

ROOT = pathlib.Path(__file__).resolve().parent.parent
sys.path.insert(0, str(ROOT / "scripts"))

failures: list[str] = []


def check(cond: bool, msg: str) -> None:
    if cond:
        print(f"ok   {msg}")
    else:
        failures.append(msg)
        print(f"FAIL {msg}", file=sys.stderr)


def load_module():
    spec = importlib.util.spec_from_file_location(
        "pin_geodata", ROOT / "scripts" / "pin-geodata.py"
    )
    mod = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(mod)
    return mod


mod = load_module()
TAG = "202612031152"
HASHES = {"geoip.dat": "c" * 64, "geosite.dat": "d" * 64}

with tempfile.TemporaryDirectory() as td:
    path = pathlib.Path(td) / "runtime-pins.json"
    doc = {
        "format": 1,
        "description": "keep me verbatim",
        "core": {"tag": "v1.7.1", "sha256": "a" * 64, "binary_sha256": "b" * 64},
        "geoip": {"tag": "OLD", "sha256": "0" * 64},
        "geosite": {"tag": "OLD", "sha256": "0" * 64},
        "extra": {"note": "forward-compatible key"},
    }
    path.write_text(json.dumps(doc, indent=2) + "\n", encoding="utf-8")

    payload = mod.runtime_pins_payload(path, TAG, HASHES)
    got = json.loads(payload)
    check(got["geoip"] == {"tag": TAG, "sha256": HASHES["geoip.dat"]},
          "refresh rewrites the geoip tag AND digest")
    check(got["geosite"] == {"tag": TAG, "sha256": HASHES["geosite.dat"]},
          "refresh rewrites the geosite tag AND digest")
    check(got["core"] == doc["core"], "the independent core pin is untouched")
    check(got["extra"] == doc["extra"] and got["description"] == doc["description"],
          "unrelated / future keys survive verbatim")

    path.write_bytes(payload)
    check(mod.runtime_pins_payload(path, TAG, HASHES) == payload,
          "a second refresh is byte-idempotent")

    broken = json.loads(payload)
    del broken["geosite"]["sha256"]
    path.write_text(json.dumps(broken, indent=2) + "\n", encoding="utf-8")
    try:
        mod.runtime_pins_payload(path, TAG, HASHES)
    except RuntimeError:
        check(True, "a malformed geo provenance block is refused, not silently skipped")
    else:
        check(False, "a malformed geo provenance block is refused, not silently skipped")

# The committed files must agree: the image installs these exact .dat files,
# and runtime-pins.json records which release the firmware carries. The runtime
# update channel resolves the newest release independently of this entry.
pins_text = (ROOT / "pins" / "rules-dat.mk").read_text(encoding="utf-8")


def pin(name: str) -> str | None:
    m = re.search(rf"^{re.escape(name)}:=(\S+)$", pins_text, re.M)
    return m.group(1) if m else None


manifest = json.loads(
    (ROOT / "package" / "oxidns" / "root" / "usr" / "share" / "oxidns" / "runtime-pins.json")
    .read_text(encoding="utf-8")
)
check(manifest["geoip"]["tag"] == pin("GEO_TAG"),
      "checked-in runtime geoip.tag matches GEO_TAG")
check(manifest["geosite"]["tag"] == pin("GEO_TAG"),
      "checked-in runtime geosite.tag matches GEO_TAG")
check(manifest["geoip"]["sha256"] == pin("GEOIP_SHA256"),
      "checked-in runtime geoip.sha256 matches GEOIP_SHA256")
check(manifest["geosite"]["sha256"] == pin("GEOSITE_SHA256"),
      "checked-in runtime geosite.sha256 matches GEOSITE_SHA256")

# The refresh must actually verify the bytes it pins, not just copy a text file.
src = (ROOT / "scripts" / "pin-geodata.py").read_text(encoding="utf-8")
check("hashlib.sha256(blob).hexdigest()" in src and "bytes hash to" in src,
      "pin-geodata hashes the .dat payloads before publishing")
check("stage.write_file(RUNTIME_PINS" in src,
      "the provenance entry is published inside the same Stage transaction")

if failures:
    print(f"test-geodata-sync: {len(failures)} check(s) failed", file=sys.stderr)
    sys.exit(1)
print("test-geodata-sync: all checks passed")
