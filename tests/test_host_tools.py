"""Read-only checks for the relocatable, pinned host-tool bundle (macOS & Linux)."""

from __future__ import annotations

import os
import shutil
import sys
import tempfile
import unittest
from pathlib import Path
from unittest.mock import patch

sys.path.insert(0, str(Path(__file__).resolve().parents[1]))

import host_platform
import host_tools


class HostToolsTests(unittest.TestCase):
    def test_reviewed_bundle_and_ca_resolve_without_picotool(self) -> None:
        self.assertEqual(host_tools.verify_bundle(), host_tools.BUNDLE)
        self.assertEqual(host_tools.tool("usbliter8ctl"), host_tools.BUNDLE / "usbliter8ctl")
        self.assertEqual(host_tools.tool("idevicerestore"), host_tools.BUNDLE / "idevicerestore")
        self.assertEqual(host_tools.tool("img4"), host_tools.BUNDLE / "img4")
        self.assertEqual(host_tools.ca_bundle(), host_tools.BUNDLE / "apple-tss-ca-bundle.pem")
        if host_platform.IS_MACOS:
            with self.assertRaisesRegex(RuntimeError, "managed natively by macOS"):
                host_tools.tool("usbmuxd")

    def test_relocated_bundle_is_selected_and_prepended(self) -> None:
        with tempfile.TemporaryDirectory() as temporary:
            moved = (Path(temporary) / "host-tools").resolve()
            shutil.copytree(host_tools.BUNDLE, moved, symlinks=True)
            with patch.dict(os.environ, {"XRA1N_TOOLS_DIR": str(moved), "PATH": "/usr/bin"}):
                host_tools.configure()
                self.assertEqual(host_tools.tool("img4"), moved / "img4")
                self.assertEqual(host_tools.ca_bundle(), moved / "apple-tss-ca-bundle.pem")
                self.assertEqual(os.environ["PATH"].split(os.pathsep)[0], str(moved))
                self.assertTrue(host_tools.tool("iproxy").is_file())

    def test_changed_binary_and_platform_guards_fail_closed(self) -> None:
        with tempfile.TemporaryDirectory() as temporary:
            moved = (Path(temporary) / "host-tools").resolve()
            shutil.copytree(host_tools.BUNDLE, moved, symlinks=True)
            (moved / "img4").write_bytes(b"changed")
            with self.assertRaisesRegex(RuntimeError, "hash-mismatched"):
                host_tools.verify_bundle(moved)
            shutil.copy2(host_tools.BUNDLE / "img4", moved / "img4")
            if host_platform.IS_MACOS:
                # Reject Linux ELF binaries even if SHA256SUMS were tampered to match.
                elf = b"\x7fELFfake-linux-binary"
                (moved / "img4").write_bytes(elf)
                (moved / "img4").chmod(0o755)
                sums = (moved / "SHA256SUMS").read_text()
                old_hash = host_tools.sha256(host_tools.BUNDLE / "img4")
                new_hash = host_tools.sha256(moved / "img4")
                (moved / "SHA256SUMS").write_text(sums.replace(old_hash, new_hash))
                with self.assertRaisesRegex(RuntimeError, "Linux ELF"):
                    host_tools.verify_bundle(moved)
            else:
                (moved / "lib/libirecovery-1.0.so.5").unlink()
                with self.assertRaisesRegex(RuntimeError, "SONAME"):
                    host_tools.verify_bundle(moved)


if __name__ == "__main__":
    unittest.main()
