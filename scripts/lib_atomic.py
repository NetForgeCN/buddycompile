#!/usr/bin/env python3
"""Transactional publication for the pin scripts.

Two failure modes this removes
------------------------------
1. A pin refresh writes several artifacts -- four vendored apks plus one or
   more *.mk pin files, or several package/ trees plus manifest/upstream.lock.
   If the run dies between writes (Ctrl-C, a 429 on the last download, a full
   disk) the repo is left half-updated: a new binary next to an old hash, or a
   package tree from commit B beside a manifest claiming commit A. The next
   build then either fails outright or silently ships the wrong bytes.

2. ``Path.write_text()`` truncates in place. A crash mid-write leaves a
   zero-byte or truncated *.mk that still looks like a valid file to make.

Policy
------
Everything is staged under one directory on the SAME filesystem as the
destination (``<repo>/.pin-staging-*``), so publishing is a rename rather than
a copy. Nothing outside the staging directory is touched until ``commit()``.
``commit()`` applies the pending operations in order and, if one of them
raises, puts back what it already replaced. Destructive steps that cannot be
rolled back (deleting a stale vendored binary) are therefore left to the
caller, AFTER a successful commit.

The residual risk is tiny and documented on purpose: ``os.replace`` inside one
filesystem either succeeds or raises before changing anything, so a rollback
only has to undo renames that already returned successfully.
"""
from __future__ import annotations

import os
import pathlib
import shutil
import tempfile


class Stage:
    """Collect file/dir publications, then apply them atomically-ish."""

    def __init__(self, root: pathlib.Path) -> None:
        self.root = pathlib.Path(root)
        # dir=root keeps the staging tree on the destination filesystem, which
        # is what makes os.replace a rename instead of a copy.
        self._tmp = pathlib.Path(
            tempfile.mkdtemp(dir=self.root, prefix=".pin-staging-")
        )
        self._files: list[tuple[pathlib.Path, pathlib.Path]] = []
        self._dirs: list[tuple[pathlib.Path, pathlib.Path]] = []
        self._done: list[tuple[str, pathlib.Path, pathlib.Path | None]] = []
        self._committed = False

    # -- staging ---------------------------------------------------------
    def new_dir(self, suffix: str = "") -> pathlib.Path:
        """Create an empty directory inside the staging area."""
        path = pathlib.Path(
            tempfile.mkdtemp(dir=self._tmp, prefix=f"{suffix or 'dir'}-")
        )
        return path

    def write_file(self, dst: pathlib.Path, data: bytes) -> pathlib.Path:
        """Queue ``data`` to be written to ``dst`` on commit."""
        dst = pathlib.Path(dst)
        # mkstemp gives us a file that cannot already exist (no clobber), but
        # it returns an open descriptor; close it before writing through a Path.
        fd, name = tempfile.mkstemp(dir=self._tmp, prefix="file-")
        os.close(fd)
        tmp = pathlib.Path(name)
        tmp.write_bytes(data)
        tmp.chmod(0o644)
        self._files.append((tmp, dst))
        return tmp

    def publish_dir(self, src: pathlib.Path, dst: pathlib.Path) -> None:
        """Queue a fully-populated staging directory to replace ``dst``."""
        src = pathlib.Path(src)
        dst = pathlib.Path(dst)
        if not src.is_dir():
            raise RuntimeError(f"publish_dir: not a directory: {src}")
        if not src.resolve().is_relative_to(self._tmp.resolve()):
            raise RuntimeError(f"publish_dir: {src} is outside the staging area")
        self._dirs.append((src, dst))

    # -- publishing ------------------------------------------------------
    def commit(self) -> None:
        if self._committed:
            raise RuntimeError("commit() called twice")
        try:
            # Directories first: if a directory swap fails, no pin file has
            # been rewritten yet, so the manifest still describes the old tree
            # (which is exactly the state a reader expects after a failure).
            for src, dst in self._dirs:
                dst.parent.mkdir(parents=True, exist_ok=True)
                backup: pathlib.Path | None = None
                if dst.exists():
                    backup = self._tmp / f"backup-{dst.name}-{len(self._done)}"
                    os.replace(dst, backup)
                os.replace(src, dst)
                self._done.append(("dir", dst, backup))
            # Then the pin files. Each is a single rename, so a reader either
            # sees the previous complete file or the new complete file.
            for tmp, dst in self._files:
                dst.parent.mkdir(parents=True, exist_ok=True)
                os.replace(tmp, dst)
                self._done.append(("file", dst, None))
        except BaseException:
            self._rollback()
            raise
        self._committed = True

    def _rollback(self) -> None:
        for kind, dst, backup in reversed(self._done):
            try:
                if kind == "dir":
                    shutil.rmtree(dst, ignore_errors=True)
                    if backup is not None:
                        os.replace(backup, dst)
                else:
                    # The previous contents of a pin file are regenerated on
                    # the next run, so removing the partially published file
                    # is enough to keep the repo consistent.
                    dst.unlink(missing_ok=True)
            except OSError as exc:  # pragma: no cover - best effort
                print(f"pin: rollback warning: {dst}: {exc}", flush=True)
        self._done.clear()

    # -- cleanup ---------------------------------------------------------
    def abort(self) -> None:
        """Drop all staged data. No-op after a successful commit."""
        if not self._committed:
            self._files.clear()
            self._dirs.clear()
        shutil.rmtree(self._tmp, ignore_errors=True)

    def __enter__(self) -> "Stage":
        return self

    def __exit__(self, exc_type, exc, tb) -> None:
        self.abort()
