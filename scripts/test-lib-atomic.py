#!/usr/bin/env python3
"""Behavioural tests for scripts/lib_atomic.py.

These run in-process against a throwaway directory, need no network and touch
no repository state, so CI can execute them on every push. They exist because
the previous revision of the helper only *looked* transactional: a failed
commit deleted the newly published file instead of restoring the old one, and
``abort()`` removed the staging directory (and with it any backup a failed
rollback still needed) regardless of whether the rollback had worked.

Run: python3 scripts/test-lib-atomic.py [-v]
"""
from __future__ import annotations

import contextlib
import io
import os
import pathlib
import shutil
import sys
import tempfile
import unittest
from unittest import mock

sys.path.insert(0, str(pathlib.Path(__file__).resolve().parent))

import lib_atomic  # noqa: E402  (path set above)
from lib_atomic import Stage  # noqa: E402


class StageTest(unittest.TestCase):
    def setUp(self) -> None:
        self.root = pathlib.Path(tempfile.mkdtemp(prefix="lib-atomic-test-"))
        self.addCleanup(shutil.rmtree, self.root, True)

    def _old_dir(self, name: str, content: str) -> pathlib.Path:
        path = self.root / name
        path.mkdir()
        (path / "old.txt").write_text(content, encoding="utf-8")
        return path

    def test_directory_is_replaced_wholesale(self) -> None:
        dst = self._old_dir("package", "old")
        with Stage(self.root) as stage:
            src = stage.new_dir("pkg")
            (src / "new.txt").write_text("new", encoding="utf-8")
            stage.publish_dir(src, dst)
            stage.commit()
        self.assertEqual(sorted(p.name for p in dst.iterdir()), ["new.txt"])
        self.assertEqual((dst / "new.txt").read_text(encoding="utf-8"), "new")

    def test_failed_commit_restores_previous_directory(self) -> None:
        dst = self._old_dir("package", "old")
        # A file where the second publication needs a directory: mkdir() then
        # fails hard, which is the cheapest deterministic mid-commit failure.
        (self.root / "blocked").write_text("not a directory", encoding="utf-8")
        with Stage(self.root) as stage:
            src = stage.new_dir("pkg")
            (src / "new.txt").write_text("new", encoding="utf-8")
            stage.publish_dir(src, dst)
            stage.write_file(self.root / "blocked" / "pins.mk", b"x")
            with self.assertRaises(OSError):
                stage.commit()
        self.assertEqual(
            (dst / "old.txt").read_text(encoding="utf-8"),
            "old",
            "the previous package tree must be back, not deleted",
        )
        self.assertFalse((dst / "new.txt").exists())

    def test_failed_commit_restores_previous_file_contents(self) -> None:
        pin = self.root / "pins" / "daemon.mk"
        pin.parent.mkdir()
        pin.write_bytes(b"OLD-PIN\n")
        (self.root / "blocked").write_text("not a directory", encoding="utf-8")
        with Stage(self.root) as stage:
            stage.write_file(pin, b"NEW-PIN\n")
            stage.write_file(self.root / "blocked" / "later.mk", b"x")
            with self.assertRaises(OSError):
                stage.commit()
        self.assertTrue(pin.exists(), "the old pin file must not be unlinked")
        self.assertEqual(pin.read_bytes(), b"OLD-PIN\n")

    def test_abort_keeps_backups_when_rollback_fails(self) -> None:
        pin = self.root / "pins" / "daemon.mk"
        pin.parent.mkdir()
        pin.write_bytes(b"OLD-PIN\n")
        other = self.root / "pins" / "other.mk"

        real_replace = os.replace
        calls = {"n": 0}

        def flaky(src, dst):  # type: ignore[no-untyped-def]
            calls["n"] += 1
            # 1: back up the old pin, 2: publish the new one, 3: publish
            # other.mk (fails), 4: restore the backup (fails again).
            if calls["n"] >= 3:
                raise OSError(28, "No space left on device", str(dst))
            return real_replace(src, dst)

        stage = Stage(self.root)
        # The failure path is supposed to shout; keep it out of the test log but
        # assert it actually says where the surviving copy is.
        noise = io.StringIO()
        with mock.patch.object(lib_atomic.os, "replace", flaky), \
                contextlib.redirect_stderr(noise):
            stage.write_file(pin, b"NEW-PIN\n")
            stage.write_file(other, b"OTHER\n")
            with self.assertRaises(OSError):
                stage.commit()
            stage.abort()
            staging = stage.staging_dir
            self.assertTrue(
                staging.exists(),
                "staging must survive a failed rollback: it holds the only copy",
            )
            backups = [p for p in staging.iterdir() if p.name.startswith("backup-")]
            self.assertEqual(len(backups), 1)
            self.assertEqual(backups[0].read_bytes(), b"OLD-PIN\n")
        self.assertIn("staging kept for manual recovery", noise.getvalue())

    def test_abort_cleans_up_after_successful_rollback(self) -> None:
        pin = self.root / "pins" / "daemon.mk"
        pin.parent.mkdir()
        pin.write_bytes(b"OLD-PIN\n")
        (self.root / "blocked").write_text("not a directory", encoding="utf-8")
        stage = Stage(self.root)
        stage.write_file(pin, b"NEW-PIN\n")
        stage.write_file(self.root / "blocked" / "later.mk", b"x")
        with self.assertRaises(OSError):
            stage.commit()
        staging = stage.staging_dir
        stage.abort()
        self.assertFalse(staging.exists())

    def test_nothing_is_published_before_commit(self) -> None:
        pin = self.root / "pins" / "daemon.mk"
        pin.parent.mkdir()
        pin.write_bytes(b"OLD-PIN\n")
        with Stage(self.root) as stage:
            stage.write_file(pin, b"NEW-PIN\n")
            self.assertEqual(pin.read_bytes(), b"OLD-PIN\n")
            stage.commit()
        self.assertEqual(pin.read_bytes(), b"NEW-PIN\n")

    def test_commit_twice_is_refused(self) -> None:
        with Stage(self.root) as stage:
            stage.write_file(self.root / "a.mk", b"a")
            stage.commit()
            with self.assertRaises(RuntimeError):
                stage.commit()

    def test_directory_outside_staging_is_refused(self) -> None:
        outside = self.root / "outside"
        outside.mkdir()
        with Stage(self.root) as stage:
            with self.assertRaises(RuntimeError):
                stage.publish_dir(outside, self.root / "package")


if __name__ == "__main__":
    loader = unittest.TestLoader()
    suite = loader.loadTestsFromModule(sys.modules[__name__])
    runner = unittest.TextTestRunner(
        verbosity=2 if "-v" in sys.argv else 0,
        stream=sys.stderr,
    )
    result = runner.run(suite)
    # verify.sh prints the last line of a passing suite, so make it a count
    # rather than unittest's bare "OK".
    print(
        f"test-lib-atomic: {result.testsRun} tests, "
        f"{len(result.failures)} failures, {len(result.errors)} errors"
    )
    sys.exit(0 if result.wasSuccessful() else 1)
