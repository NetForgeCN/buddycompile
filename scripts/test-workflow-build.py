#!/usr/bin/env python3
"""Assert the firmware build retry strategy in .github/workflows/build.yml.

The build tries a parallel pass first, then a real serial pass when that
fails. A `make -jN || make -j1` fallback would hide the failed pass; an
explicit if/then retry keeps both passes visible in the log.

Run: python3 scripts/test-workflow-build.py
"""
from __future__ import annotations

import pathlib
import re

LINES = (
    pathlib.Path(__file__).resolve().parent.parent / ".github/workflows/build.yml"
).read_text().splitlines()


def job_block(name: str) -> list[str]:
    start = next(i for i, l in enumerate(LINES) if l == f"  {name}:")
    # A job header is exactly two spaces + identifier + colon. Comments and
    # block-scalar text also start with two spaces, so a loose endswith(":")
    # test stops at the wrong place.
    end = next(
        i
        for i in range(start + 1, len(LINES))
        if re.match(r"^  [A-Za-z][A-Za-z0-9_-]*:\s*$", LINES[i])
    )
    return LINES[start:end]


def main() -> int:
    block = job_block("build")
    steps = "\n".join(block)
    code = "\n".join(l for l in block if not l.lstrip().startswith("#"))
    if "|| make -j1" in code or '|| make -j"$(nproc)"' in code:
        return 1
    m = re.search(r"- name: 编译固件\n(?:.*\n)*?\s+run: \|\n((?:\s+.*\n)+)", steps)
    if not m:
        return 1
    body = m.group(1)
    return 0 if (
        'make -j"$(nproc)"' in body
        and re.search(r"\bmake\s+-j1\s+V=s\b", body)
    ) else 1


if __name__ == "__main__":
    raise SystemExit(main())
