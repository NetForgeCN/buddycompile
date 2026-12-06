#!/usr/bin/env python3
"""Assertions on the cross-repository package publication job in build.yml.

Called by verify.sh with one mode argument. Keeping these in Python avoids
fighting shell quoting around `${{ secrets... }}` and heredocs inside the
double-quoted `check` strings.

Modes:
  no-write    publish-packages must not carry contents: write
  every-build job must run after every successful build, not only tagged ones
  token-scope the PAT appears only in the check and upload step env blocks
  repos       the three target repos share the release tag, defaulting to buddy-latest
  secret-call the tag release workflow forwards the PAT through workflow_call
  serial-build parallel first, with a real serial retry on failure
"""
from __future__ import annotations

import pathlib
import re
import sys

ROOT = pathlib.Path(__file__).resolve().parent.parent
LINES = (ROOT / ".github/workflows/build.yml").read_text().splitlines()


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
    if len(sys.argv) != 2:
        print("usage: test-workflow-packages.py <mode>", file=sys.stderr)
        return 2
    mode = sys.argv[1]
    block = job_block("publish-packages")
    text = "\n".join(block)

    if mode == "no-write":
        # Only actual permission declarations count, not comments describing
        # the neighbouring publish job (which does hold contents: write).
        decls = [
            l
            for l in block
            if not l.lstrip().startswith("#") and "contents: write" in l
        ]
        return 1 if decls else 0

    if mode == "every-build":
        ok = "needs: [check-config, build]" in text and "inputs.publish" not in text
        return 0 if ok else 1

    if mode == "token-scope":
        # Exactly two env bindings: the availability probe and the upload step.
        hits = [l for l in block if "secrets.PACKAGE_PUBLISH_TOKEN" in l]
        return 0 if len(hits) == 2 else 1

    if mode == "repos":
        wanted = "for repo in luci-app-oxidns luci-app-hevsocks5 luci-app-lucky;"
        # Version tags are shared by all four repos; plain builds still roll
        # buddy-latest, so both branches must be present in the upload step.
        ok = (
            "buddy-latest" in text
            and wanted in text
            and "NetForgeCN/$repo" in text
            and "REF_NAME" in text
            and "REQUESTED_TAG" in text
        )
        return 0 if ok else 1

    if mode == "secret-call":
        # workflow_call does not inherit secrets. The release caller must pass
        # the PAT explicitly and the callee must declare it, otherwise the
        # tagged run silently skips all three package releases.
        caller = (ROOT / ".github/workflows/release.yml").read_text()
        declared = re.search(
            r"(?m)^\s+PACKAGE_PUBLISH_TOKEN:\s*$", "\n".join(LINES[:45])
        )
        forwarded = "PACKAGE_PUBLISH_TOKEN: ${{ secrets.PACKAGE_PUBLISH_TOKEN }}" in caller
        return 0 if declared and forwarded else 1

    if mode == "serial-build":
        # Parallel first, then a REAL serial pass on failure. A `make -jN ||
        # make -j1` fallback hides the failed pass; an explicit if/then retry
        # keeps both passes visible in the log. Both commands must be present.
        build_block = job_block("build")
        steps = "\n".join(build_block)
        code = "\n".join(l for l in build_block if not l.lstrip().startswith("#"))
        if "|| make -j1" in code or "|| make -j\"$(nproc)\"" in code:
            return 1
        m = re.search(r"- name: 编译固件\n(?:.*\n)*?\s+run: \|\n((?:\s+.*\n)+)", steps)
        if not m:
            return 1
        body = m.group(1)
        return 0 if (
            'make -j"$(nproc)"' in body
            and re.search(r"\bmake\s+-j1\s+V=s\b", body)
        ) else 1

    print(f"unknown mode: {mode}", file=sys.stderr)
    return 2


if __name__ == "__main__":
    raise SystemExit(main())
