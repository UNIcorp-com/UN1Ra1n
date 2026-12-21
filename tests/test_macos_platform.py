"""macOS-native host logic tests (IOKit USB, native usbmuxd, serial, tar, img4)."""

from __future__ import annotations

import io
import os
import plistlib
import subprocess
import sys
import tarfile
import tempfile
import unittest
from pathlib import Path
from unittest.mock import Mock, patch

ROOT = Path(__file__).resolve().parents[1]
sys.path.insert(0, str(ROOT))

import host_platform
import host_tools


@unittest.skipUnless(host_platform.IS_MACOS, "macOS-specific host tests")
class MacOSPlatformTests(unittest.TestCase):
    def test_ioreg_plist_parsing_distinguishes_reenumerations(self) -> None:
        tree_first = plistlib.dumps({
            "IORegistryEntryName": "Root",
            "IORegistryEntryChildren": [{
                "IORegistryEntryName": "AppleT8112USBXHCI",
                "IORegistryEntryChildren": [
                    {
                        "IORegistryEntryName": "iPhone",
                        "idVendor": 0x05AC,
                        "idProduct": 0x12A8,
                        "locationID": 0x01100000,
                        "USB Address": 3,
                        "sessionID": 1001,
                        "IORegistryEntryID": 0x100002001,
                    },
                    {
                        "IORegistryEntryName": "OtherVendor",
                        "idVendor": 0x2E8A,
                        "idProduct": 0x000A,
                        "locationID": 0x01200000,
                        "USB Address": 2,
                        "sessionID": 900,
                        "IORegistryEntryID": 0x100001001,
                    },
                ],
            }],
        })
        tree_second = plistlib.dumps({
            "IORegistryEntryName": "Root",
            "IORegistryEntryChildren": [{
                "IORegistryEntryName": "iPhone",
                "idVendor": 0x05AC,
                "idProduct": 0x12A8,
                "locationID": 0x01100000,
                "USB Address": 4,
                "sessionID": 1002,
                "IORegistryEntryID": 0x100002002,
            }],
        })
        first = [d for d in host_platform.parse_ioreg_usb_plist(tree_first) if d.vendor_id == 0x05AC]
        second = [d for d in host_platform.parse_ioreg_usb_plist(tree_second) if d.vendor_id == 0x05AC]
        self.assertEqual(len(first), 1)
        self.assertEqual(len(second), 1)
        self.assertNotEqual(first[0].address_key(), second[0].address_key())

    def test_stop_processes_refuses_to_kill_system_usbmuxd(self) -> None:
        with self.assertRaisesRegex(RuntimeError, "refusing to terminate macOS system usbmuxd"):
            host_platform.stop_processes_by_name(("usbmuxd",))

    def test_pid_alive_and_ps_lookup_work_without_proc(self) -> None:
        self.assertTrue(host_platform.pid_alive(os.getpid()))
        self.assertFalse(host_platform.pid_alive(999999999))
        ps_out = f"  {os.getpid()} python3 /tmp/dcsd_logger.py\n  42424 python3 /tmp/dcsd_logger.py\n"
        with patch.object(host_platform.subprocess, "run", return_value=Mock(returncode=0, stdout=ps_out)):
            self.assertEqual(host_platform.find_pids_by_arg("/tmp/dcsd_logger.py"), {42424})

    def test_serial_device_resolution_uses_macos_callout_paths(self) -> None:
        with tempfile.TemporaryDirectory() as directory:
            dev = Path(directory)
            with patch.dict(os.environ, {}, clear=False):
                os.environ.pop("XRA1N_SERIAL_DEVICE", None)
                with self.assertRaisesRegex(RuntimeError, "no macOS USB serial device"):
                    host_platform.resolve_serial_device(dev_dir=dev)
                modem = dev / "cu.usbmodem14201"
                modem.write_text("")
                self.assertEqual(host_platform.resolve_serial_device(dev_dir=dev), modem)
                second = dev / "cu.usbserial-DCSD01"
                second.write_text("")
                with self.assertRaisesRegex(RuntimeError, "multiple macOS USB serial devices"):
                    host_platform.resolve_serial_device(dev_dir=dev)
                self.assertEqual(
                    host_platform.resolve_serial_device(explicit=second, dev_dir=dev),
                    second,
                )
            with patch.dict(os.environ, {"XRA1N_SERIAL_DEVICE": str(modem)}):
                self.assertEqual(host_platform.resolve_serial_device(dev_dir=dev), modem)

    def test_bsd_tar_command_strips_appledouble_metadata(self) -> None:
        with tempfile.TemporaryDirectory() as directory:
            root = Path(directory)
            (root / "hello.txt").write_bytes(b"clean payload\n")
            cmd, env = host_platform.tar_create_command(root)
            self.assertEqual(env.get("COPYFILE_DISABLE"), "1")
            self.assertIn("--no-mac-metadata", cmd)
            self.assertIn("--no-xattrs", cmd)
            archive_bytes = subprocess.check_output(cmd, env=env)
            with tarfile.open(fileobj=io.BytesIO(archive_bytes), mode="r:*") as archive:
                names = archive.getnames()
            self.assertFalse(any("._" in name for name in names))
            self.assertTrue(any(name.endswith("hello.txt") for name in names))

    def test_bundled_macos_img4_roundtrips_im4p_and_ticket(self) -> None:
        img4 = host_tools.tool("img4")
        # Structurally valid DER IM4M: SEQUENCE { IA5String "IM4M", INTEGER 0, SET {}, OCTET STRING sig, SEQUENCE certs }.
        body = b"\x16\x04IM4M\x02\x01\x00\x31\x00\x04\x10" + (b"\x00" * 16) + b"\x30\x00"
        ticket_bytes = bytes([0x30, len(body)]) + body
        payload_v1 = b"XRa1n macOS arm64 payload v1\n" * 64
        payload_v2 = b"XRa1n macOS arm64 payload v2!\n" * 64
        with tempfile.TemporaryDirectory() as directory:
            work = Path(directory)
            raw1 = work / "ibec1.raw"
            raw2 = work / "ibec2.raw"
            ticket = work / "apticket.im4m"
            im4p = work / "ibec.im4p"
            img4_out = work / "iBEC.img4"
            replaced_img4 = work / "iBEC.replaced.img4"
            extracted_raw = work / "extracted.raw"
            extracted_v2 = work / "extracted_v2.raw"
            extracted_ticket = work / "extracted.im4m"
            raw1.write_bytes(payload_v1)
            raw2.write_bytes(payload_v2)
            ticket.write_bytes(ticket_bytes)

            # Plain wrap (-A -T ibec)
            subprocess.run([str(img4), "-i", str(raw1), "-o", str(im4p), "-A", "-T", "ibec"], check=True)
            self.assertIn(b"\x16\x04IM4P", im4p.read_bytes()[:32])
            self.assertIn(b"\x16\x04ibec", im4p.read_bytes()[:64])

            # Attach ticket (-M) and extract ticket (-m) + raw payload
            subprocess.run([str(img4), "-i", str(im4p), "-o", str(img4_out), "-M", str(ticket)], check=True)
            subprocess.run([str(img4), "-i", str(img4_out), "-m", str(extracted_ticket)], check=True)
            self.assertEqual(extracted_ticket.read_bytes(), ticket_bytes)
            subprocess.run([str(img4), "-i", str(img4_out), "-o", str(extracted_raw)], check=True)
            self.assertEqual(extracted_raw.read_bytes(), payload_v1)

            # Replace payload (-R) + attach ticket (-M) + FourCC (-T)
            subprocess.run(
                [str(img4), "-i", str(im4p), "-o", str(replaced_img4), "-R", str(raw2), "-M", str(ticket), "-T", "ibec"],
                check=True,
            )
            subprocess.run([str(img4), "-i", str(replaced_img4), "-o", str(extracted_v2)], check=True)
            self.assertEqual(extracted_v2.read_bytes(), payload_v2)

    def test_macos_shell_scripts_and_tools_smoke(self) -> None:
        for script in (ROOT / "tools/ssh-normal.sh", ROOT / "tools/setup-macos.sh"):
            subprocess.run(["bash", "-n", str(script)], check=True)
        idevicerestore = host_tools.tool("idevicerestore")
        version = subprocess.check_output([str(idevicerestore), "--version"], text=True)
        self.assertIn("idevicerestore", version)
        usbliter8ctl = host_tools.tool("usbliter8ctl")
        help_out = subprocess.check_output([str(usbliter8ctl), "--help"], text=True)
        self.assertIn("boot", help_out)

    def test_activation_backup_helper_reads_and_validates_four_files(self) -> None:
        import importlib.util
        spec = importlib.util.spec_from_file_location(
            "backup_activation_mnt2", ROOT / "activation/backup_activation_mnt2.py"
        )
        assert spec is not None and spec.loader is not None
        mod = importlib.util.module_from_spec(spec)
        spec.loader.exec_module(mod)

        uuid = "11111111-2222-3333-4444-555555555555"
        remote_files = {
            f"/mnt2/containers/Data/System/{uuid}/Library/activation_records/activation_record.plist":
                plistlib.dumps({"ActivationState": "Activated"}),
            f"/mnt2/containers/Data/System/{uuid}/Library/internal/data_ark.plist":
                plistlib.dumps({"-ActivationState": "Activated"}),
            "/mnt2/mobile/Library/FairPlay/iTunes_Control/iTunes/IC-Info.sisv":
                b"FAIRPLAY-SISV-BYTES",
            "/mnt2/wireless/Library/Preferences/com.apple.commcenter.device_specific_nobackup.plist":
                plistlib.dumps({"kPostponementTicket": "ok"}),
        }

        class FakeUSB:
            def script(self, cmd: str) -> str:
                if "mount_apfs -o rdonly" in cmd:
                    return "DATA_MOUNT_OK\n"
                if "activation_record.plist" in cmd and "find " in cmd:
                    return f"/mnt2/containers/Data/System/{uuid}/Library/activation_records/activation_record.plist\n"
                if "data_ark.plist" in cmd and "find " in cmd:
                    return f"/mnt2/containers/Data/System/{uuid}/Library/internal/data_ark.plist\n"
                if cmd.startswith("test -f "):
                    return "YES\n"
                return ""

            def read(self, path: str) -> bytes:
                return remote_files[path]

        with tempfile.TemporaryDirectory() as directory:
            out = Path(directory)
            digests = mod.backup(out, usb=FakeUSB())
            self.assertEqual(set(digests), set(mod.DEVICE_SPECIFIC))
            for name in mod.DEVICE_SPECIFIC:
                self.assertTrue((out / name).is_file())
            with self.assertRaisesRegex(RuntimeError, "refusing to overwrite"):
                mod.backup(out, usb=FakeUSB())
            mod.backup(out, force=True, usb=FakeUSB())

    def test_offline_finalizer_builds_clean_debian_archive(self) -> None:
        import importlib.util
        spec = importlib.util.spec_from_file_location(
            "xra1n_finalize_offline", ROOT / "tools/xra1n-finalize-offline.py"
        )
        assert spec is not None and spec.loader is not None
        mod = importlib.util.module_from_spec(spec)
        spec.loader.exec_module(mod)

        deb_bytes = mod.build_deb(
            "Package: testpkg\nVersion: 1.0\nArchitecture: iphoneos-arm64\nDescription: test\n",
            [("./", None, 0o755), ("./var/jb/usr/bin/hello", b"#!/bin/sh\n", 0o755)],
        )
        self.assertTrue(deb_bytes.startswith(b"!<arch>\n"))
        with tempfile.TemporaryDirectory() as directory:
            deb = Path(directory) / "testpkg.deb"
            deb.write_bytes(deb_bytes)
            members = subprocess.check_output(["ar", "-t", str(deb)], text=True).splitlines()
            self.assertEqual(members, ["debian-binary", "control.tar.gz", "data.tar.gz"])
            data_tar = subprocess.check_output(["ar", "-p", str(deb), "data.tar.gz"])
            with tarfile.open(fileobj=io.BytesIO(data_tar), mode="r:gz") as tf:
                names = tf.getnames()
            self.assertFalse(any("._" in n for n in names))
            self.assertIn("./var/jb/usr/bin/hello", names)


if __name__ == "__main__":
    unittest.main()
