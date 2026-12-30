#!/usr/bin/env python3
"""Transactional publication for the pin scripts.

A pin refresh publishes several artifacts together (cache apks plus *.mk pins,
or package/ trees plus manifest/upstream.lock). Staging them on the same
filesystem as the destination (``<repo>/.pin-staging-*``) keeps publication
atomic: nothing outside staging is touched until ``commit()``, and a crash
mid-write can never leave a truncated pin file or a new binary beside an old
hash.

``commit()`` backs up every existing destination before replacing it. A failed
publication restores those backups rather than deleting them. If a rollback
itself fails, staging is kept on disk because it holds the only remaining copy
of the previous contents, and ``abort()`` prints its path.

Requires Python 3.9+ (``Path.is_relative_to``); checked at import time.
"""
from __future__ import annotations

import os
import pathlib
import shutil
import sys
import tempfile

if sys.version_info < (3, 9):  # pragma: no cover - import-time guard
    raise RuntimeError(
        "scripts/lib_atomic.py requires Python 3.9 or newer "
        f"(Path.is_relative_to); this interpreter is {sys.version.split()[0]}"
    )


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
        # Each applied step: [kind, destination, backup or None, published?].
        # ``published`` matters because a failure can happen after the old
        # contents were moved aside but before the new ones arrived.
        self._done: list[list] = []
        self._committed = False
        self._rollback_failed = False

    @property
    def staging_dir(self) -> pathlib.Path:
        """Where undelivered files and rollback backups live."""
        return self._tmp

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
                self._publish("dir", src, dst)
            # Then the pin files. Each is a single rename, so a reader either
            # sees the previous complete file or the new complete file.
            for tmp, dst in self._files:
                self._publish("file", tmp, dst)
        except BaseException:
            self._rollback()
            raise
        self._committed = True

    def _publish(self, kind: str, src: pathlib.Path, dst: pathlib.Path) -> None:
        dst.parent.mkdir(parents=True, exist_ok=True)
        entry: list = [kind, dst, None, False]
        self._done.append(entry)
        if dst.exists() or dst.is_symlink():
            backup = self._tmp / f"backup-{len(self._done):02d}-{dst.name}"
            os.replace(dst, backup)
            entry[2] = backup
        os.replace(src, dst)
        entry[3] = True

    def _rollback(self) -> None:
        """Put every applied step back. Best effort, but never silent."""
        while self._done:
            kind, dst, backup, published = self._done.pop()
            try:
                if published:
                    if kind == "dir":
                        shutil.rmtree(dst)
                    else:
                        dst.unlink()
                if backup is not None:
                    os.replace(backup, dst)
            except OSError as exc:  # pragma: no cover - needs an induced fault
                self._rollback_failed = True
                print(f"pin: rollback FAILED for {dst}: {exc}", file=sys.stderr)
                if backup is not None:
                    print(
                        f"pin: the previous contents are still at {backup}",
                        file=sys.stderr,
                    )

    # -- cleanup ---------------------------------------------------------
    def abort(self) -> None:
        """Drop all staged data. No-op after a successful commit."""
        if not self._committed:
            self._files.clear()
            self._dirs.clear()
        if self._rollback_failed:
            # Keep the backups: this directory is the only remaining copy of
            # whatever the rollback could not put back. Deleting it would make
            # a recoverable failure permanent.
            print(
                f"pin: staging kept for manual recovery: {self._tmp}",
                file=sys.stderr,
            )
            return
        shutil.rmtree(self._tmp, ignore_errors=True)

    def __enter__(self) -> "Stage":
        return self

    def __exit__(self, exc_type, exc, tb) -> None:
        self.abort()
