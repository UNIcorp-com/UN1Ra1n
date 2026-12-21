#!/usr/bin/env python3
"""Read-only backup of device-specific XR activation records over SSHRD.

Mounts the APFS Data volume (/mnt2) read-only, locates the four device-specific
activation files required by restore_activation_mnt2.py, validates their format
and readback hashes, and writes them atomically into activation/ (gitignored).
Never modifies the device.
"""

from __future__ import annotations

import argparse
import hashlib
import os
import plistlib
import sys
import tempfile
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
HERE = Path(__file__).resolve().parent
if str(ROOT) not in sys.path:
    sys.path.insert(0, str(ROOT))

from host_tools import configure as configure_host_tools  # noqa: E402
import install_sshrd_userland as installer  # noqa: E402


MOUNT_DATA_RDONLY = r'''
set -eu
export PATH=/usr/bin:/bin:/usr/sbin:/sbin:/usr/libexec:/System/Library/Filesystems/apfs.fs
apfs_util=/System/Library/Filesystems/apfs.fs/apfs.util
volume_for_role() {
  wanted="$1"
  for dev in /dev/disk1s[1-9] /dev/disk0s1s[1-9]; do
    [ -e "$dev" ] || continue
    role=$("$apfs_util" -p "$dev" 2>/dev/null) || true
    [ "$role" = "$wanted" ] && { printf '%s\n' "$dev"; return 0; }
  done
  return 1
}
data=$(volume_for_role Data) || { echo 'missing APFS Data role' >&2; exit 1; }
[ -d /mnt2 ] || { echo 'missing /mnt2' >&2; exit 1; }
if ! /sbin/mount | /usr/bin/grep -q ' on /mnt2 '; then
  /sbin/mount_apfs -o rdonly "$data" /mnt2
fi
/sbin/mount | /usr/bin/grep ' on /mnt2 '
printf 'DATA_MOUNT_OK\n'
'''

DEVICE_SPECIFIC = (
    "activation_record.plist",
    "mobileactivationd_data_ark.plist",
    "IC-Info.sisv",
    "com.apple.commcenter.device_specific_nobackup.plist",
)
GENERIC_REQUIRED = (
    "disabled.plist",
    "com.apple.purplebuddy.plist",
)


def _find_single(usb: installer.USBSSH, pattern_cmd: str, label: str) -> str:
    found = [line.strip() for line in usb.script(pattern_cmd).splitlines() if line.strip()]
    if len(found) != 1:
        raise RuntimeError(
            f"expected exactly 1 {label} on /mnt2, found {len(found)}: {found!r} "
            "(ensure iOS was activated with no passcode before booting SSHRD)"
        )
    return found[0]


def discover_sources(usb: installer.USBSSH) -> dict[str, str]:
    """Locate the four device-specific activation paths on read-only /mnt2."""
    act_record = _find_single(
        usb,
        "find /mnt2/containers/Data/System -maxdepth 4 -type f "
        "-path '*/Library/activation_records/activation_record.plist' -print 2>/dev/null || true",
        "activation_record.plist",
    )
    data_ark = _find_single(
        usb,
        "find /mnt2/containers/Data/System -maxdepth 4 -type f "
        "-path '*/Library/internal/data_ark.plist' -print 2>/dev/null || true",
        "data_ark.plist",
    )
    return {
        "activation_record.plist": act_record,
        "mobileactivationd_data_ark.plist": data_ark,
        "IC-Info.sisv": "/mnt2/mobile/Library/FairPlay/iTunes_Control/iTunes/IC-Info.sisv",
        "com.apple.commcenter.device_specific_nobackup.plist": (
            "/mnt2/wireless/Library/Preferences/com.apple.commcenter.device_specific_nobackup.plist"
        ),
    }


def validate_payload(name: str, data: bytes) -> None:
    if not data:
        raise RuntimeError(f"empty activation payload read from device: {name}")
    if name.endswith(".plist"):
        try:
            parsed = plistlib.loads(data)
        except Exception as error:
            raise RuntimeError(
                f"{name} is not a valid plist (volume may be encrypted — disable passcode in iOS first): {error}"
            ) from error
        if not isinstance(parsed, dict) or not parsed:
            raise RuntimeError(f"{name} decoded to an empty or non-dict plist")


def atomic_write(path: Path, data: bytes) -> None:
    path.parent.mkdir(parents=True, exist_ok=True)
    fd, tmp_name = tempfile.mkstemp(prefix=f".{path.name}.", dir=path.parent)
    try:
        with os.fdopen(fd, "wb") as handle:
            handle.write(data)
            handle.flush()
            os.fsync(handle.fileno())
        os.chmod(tmp_name, 0o600)
        os.replace(tmp_name, path)
    finally:
        if os.path.exists(tmp_name):
            os.unlink(tmp_name)


def backup(output_dir: Path, *, force: bool = False, usb: installer.USBSSH | None = None) -> dict[str, str]:
    output_dir = output_dir.expanduser().resolve()
    existing = [name for name in DEVICE_SPECIFIC if (output_dir / name).exists()]
    if existing and not force:
        raise RuntimeError(
            f"refusing to overwrite existing activation backup in {output_dir}: {', '.join(existing)} "
            "(pass --force to overwrite)"
        )

    owns_usb = usb is None
    if usb is None:
        configure_host_tools()
        usb = installer.USBSSH(ROOT / "logs/install/activation-backup")
    try:
        if owns_usb:
            usb.start()
        mount_out = usb.script(MOUNT_DATA_RDONLY)
        if "DATA_MOUNT_OK" not in mount_out:
            raise RuntimeError(f"failed to mount /mnt2 read-only: {mount_out!r}")
        sources = discover_sources(usb)
        pulled: dict[str, tuple[bytes, str]] = {}
        for name, remote in sources.items():
            exists = usb.script(f"test -f {installer.q(remote)} && echo YES || true").strip()
            if exists != "YES":
                raise RuntimeError(f"missing on device: {remote}")
            first = usb.read(remote)
            second = usb.read(remote)
            if first != second:
                raise RuntimeError(f"unstable readback for {remote}")
            validate_payload(name, first)
            pulled[name] = (first, hashlib.sha256(first).hexdigest())
            print(f"[+] read {remote} ({len(first)} bytes, sha256={pulled[name][1]})", flush=True)

        digests: dict[str, str] = {}
        for name, (data, digest_hex) in pulled.items():
            dest = output_dir / name
            atomic_write(dest, data)
            if hashlib.sha256(dest.read_bytes()).hexdigest() != digest_hex:
                raise RuntimeError(f"host write verification failed: {dest}")
            digests[name] = digest_hex
            print(f"[+] saved {dest}", flush=True)

        missing_generic = [name for name in GENERIC_REQUIRED if not (output_dir / name).is_file()]
        if missing_generic:
            print(f"[!] note: generic files absent in {output_dir}: {', '.join(missing_generic)}", flush=True)
        else:
            print(f"[+] all 6 inputs for restore_activation_mnt2.py are ready in {output_dir}", flush=True)
        return digests
    finally:
        if owns_usb:
            usb.close()


def main() -> None:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument(
        "--output-dir",
        type=Path,
        default=HERE,
        help="directory to store the 4 device-specific activation files (default: activation/)",
    )
    parser.add_argument("--force", action="store_true", help="overwrite existing activation backup files")
    args = parser.parse_args()
    backup(args.output_dir, force=args.force)


if __name__ == "__main__":
    try:
        main()
    except (OSError, RuntimeError) as error:
        raise SystemExit(f"[!] {error}") from error
