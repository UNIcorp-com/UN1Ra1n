"""Native macOS (Darwin) host primitives for XRa1n, with Linux fallback.

Replaces Linux-only host assumptions (lsusb, /proc, /dev/ttyACM0, standalone
usbmuxd lifecycle, GNU tar xattr defaults) with native macOS mechanisms:
- IOKit USB enumeration via `ioreg -p IOUSB -l -w 0 -a` (XML plist)
- Apple's native LaunchDaemon `/var/run/usbmuxd` (never killed or respawned)
- BSD `ps` and `os.kill(pid, 0)` process inspection (no `/proc`)
- macOS callout serial discovery (`/dev/cu.usbmodem*`, `/dev/cu.usbserial*`)
- BSD `tar` with `COPYFILE_DISABLE=1 --no-mac-metadata --no-xattrs`
"""

from __future__ import annotations

import ctypes.util
import os
import plistlib
import re
import stat
import subprocess
import sys
from dataclasses import dataclass
from pathlib import Path
from typing import Iterable


IS_MACOS = sys.platform == "darwin"
APPLE_VENDOR_ID = 0x05AC
USBMUXD_SOCKET = Path("/var/run/usbmuxd")
HOMEBREW_BIN_DIRS = (Path("/opt/homebrew/bin"), Path("/usr/local/bin"))
MACOS_SYSTEM_BIN_DIRS = (Path("/usr/sbin"), Path("/sbin"), Path("/usr/bin"), Path("/bin"))
LIBUSB_CANDIDATES = (
    "/opt/homebrew/lib/libusb-1.0.dylib",
    "/opt/homebrew/opt/libusb/lib/libusb-1.0.dylib",
    "/usr/local/lib/libusb-1.0.dylib",
    "/usr/local/opt/libusb/lib/libusb-1.0.dylib",
    "/opt/local/lib/libusb-1.0.dylib",
)


@dataclass(frozen=True)
class USBDevice:
    vendor_id: int
    product_id: int
    name: str = ""
    location_id: int = 0
    usb_address: int = 0
    session_id: int = 0
    registry_entry_id: int = 0
    serial_number: str = ""
    raw_line: str = ""

    def address_key(self) -> str:
        """Return a stable string that changes whenever the device re-enumerates."""
        if self.raw_line:
            return self.raw_line
        return (
            f"{self.vendor_id:04x}:{self.product_id:04x} "
            f"loc=0x{self.location_id:08x} addr={self.usb_address} "
            f"sess={self.session_id} reg=0x{self.registry_entry_id:x}"
        )


def parse_ioreg_usb_plist(raw: bytes) -> list[USBDevice]:
    """Extract USB devices from `ioreg -p IOUSB -l -w 0 -a` plist output."""
    if not raw.strip():
        return []
    document = plistlib.loads(raw)
    devices: list[USBDevice] = []
    seen_ids: set[int] = set()

    def walk(node: object) -> None:
        if isinstance(node, list):
            for item in node:
                walk(item)
            return
        if not isinstance(node, dict):
            return
        vendor = node.get("idVendor")
        product = node.get("idProduct")
        if isinstance(vendor, int) and isinstance(product, int):
            reg_id = node.get("IORegistryEntryID")
            reg_int = reg_id if isinstance(reg_id, int) else 0
            if reg_int == 0 or reg_int not in seen_ids:
                if reg_int:
                    seen_ids.add(reg_int)
                serial = node.get("USB Serial Number") or node.get("kUSBSerialNumberString") or ""
                devices.append(
                    USBDevice(
                        vendor_id=vendor,
                        product_id=product,
                        name=str(node.get("IORegistryEntryName") or ""),
                        location_id=int(node.get("locationID") or 0),
                        usb_address=int(node.get("USB Address") or 0),
                        session_id=int(node.get("sessionID") or 0),
                        registry_entry_id=reg_int,
                        serial_number=str(serial),
                    )
                )
        children = node.get("IORegistryEntryChildren")
        if isinstance(children, list):
            for child in children:
                walk(child)

    walk(document)
    return devices


def parse_lsusb_output(text: str) -> list[USBDevice]:
    """Parse Linux `lsusb` output into USBDevice entries."""
    devices: list[USBDevice] = []
    pattern = re.compile(
        r"Bus\s+(?P<bus>\d+)\s+Device\s+(?P<dev>\d+):\s+ID\s+"
        r"(?P<vid>[0-9a-fA-F]{4}):(?P<pid>[0-9a-fA-F]{4})(?:\s+(?P<name>.*))?"
    )
    for line in text.splitlines():
        stripped = line.strip()
        match = pattern.search(stripped)
        if not match:
            continue
        devices.append(
            USBDevice(
                vendor_id=int(match.group("vid"), 16),
                product_id=int(match.group("pid"), 16),
                name=(match.group("name") or "").strip(),
                location_id=int(match.group("bus")),
                usb_address=int(match.group("dev")),
                raw_line=stripped,
            )
        )
    return devices


def list_apple_usb_devices() -> list[USBDevice]:
    """List currently attached Apple (0x05ac) USB devices."""
    if IS_MACOS:
        ioreg = "/usr/sbin/ioreg" if Path("/usr/sbin/ioreg").is_file() else "ioreg"
        result = subprocess.run(
            [ioreg, "-p", "IOUSB", "-l", "-w", "0", "-a"],
            capture_output=True,
            check=True,
        )
        devices = parse_ioreg_usb_plist(result.stdout)
    else:
        result = subprocess.run(["lsusb"], capture_output=True, text=True, check=True)
        devices = parse_lsusb_output(result.stdout)
    return [dev for dev in devices if dev.vendor_id == APPLE_VENDOR_ID]


def apple_usb_addresses(*products: str) -> list[str]:
    """Return canonical enumeration keys for matching Apple USB PIDs (hex strings)."""
    wanted = {int(product, 16) for product in products}
    return [
        dev.address_key()
        for dev in list_apple_usb_devices()
        if dev.product_id in wanted
    ]


def usb_has(product: str) -> bool:
    """Return True if at least one Apple USB device with hex PID `product` is present."""
    return bool(apple_usb_addresses(product))


def ensure_usbmuxd_ready(socket_path: Path = USBMUXD_SOCKET) -> None:
    """Verify Apple's native usbmuxd socket is present on macOS."""
    if not IS_MACOS:
        return
    try:
        info = socket_path.stat()
    except OSError as error:
        raise RuntimeError(
            f"macOS native usbmuxd socket is missing: {socket_path}; "
            "ensure Apple Mobile Device / com.apple.usbmuxd service is running"
        ) from error
    if not stat.S_ISSOCK(info.st_mode):
        raise RuntimeError(f"expected Unix socket at {socket_path}")


def pid_alive(pid: int) -> bool:
    """Return True if `pid` exists, without relying on Linux /proc."""
    if pid <= 0:
        return False
    try:
        os.kill(pid, 0)
        return True
    except ProcessLookupError:
        return False
    except PermissionError:
        return True


def find_pids_by_arg(needle: str) -> set[int]:
    """Find PIDs (excluding current process) whose command line contains `needle`."""
    current = os.getpid()
    victims: set[int] = set()
    if IS_MACOS:
        result = subprocess.run(
            ["ps", "-axo", "pid=,command="],
            capture_output=True,
            text=True,
            check=False,
        )
        if result.returncode != 0:
            return victims
        for line in result.stdout.splitlines():
            stripped = line.strip()
            if not stripped:
                continue
            parts = stripped.split(None, 1)
            if len(parts) != 2:
                continue
            try:
                pid = int(parts[0])
            except ValueError:
                continue
            if pid != current and needle in parts[1]:
                victims.add(pid)
        return victims

    needle_bytes = needle.encode()
    for proc in Path("/proc").glob("[0-9]*"):
        try:
            pid = int(proc.name)
            argv = (proc / "cmdline").read_bytes().split(b"\0")
        except (OSError, ValueError):
            continue
        if pid != current and any(needle_bytes in arg for arg in argv):
            victims.add(pid)
    return victims


def stop_processes_by_name(names: Iterable[str]) -> None:
    """Stop stale user-owned helper processes (never macOS system usbmuxd)."""
    for name in names:
        if IS_MACOS and name == "usbmuxd":
            raise RuntimeError("refusing to terminate macOS system usbmuxd daemon")
        subprocess.run(
            ["pkill", "-x", name],
            stdout=subprocess.DEVNULL,
            stderr=subprocess.DEVNULL,
            check=False,
        )


def serial_candidates(dev_dir: Path = Path("/dev")) -> list[Path]:
    """List USB serial callout devices suitable for DCSD capture."""
    if IS_MACOS:
        found: list[Path] = []
        for pattern in ("cu.usbmodem*", "cu.usbserial*"):
            found.extend(sorted(dev_dir.glob(pattern)))
        return found
    found = []
    for pattern in ("ttyACM*", "ttyUSB*"):
        found.extend(sorted(dev_dir.glob(pattern)))
    return found


def resolve_serial_device(explicit: Path | None = None, *, dev_dir: Path = Path("/dev")) -> Path:
    """Resolve the DCSD serial device path for this host."""
    if explicit is not None:
        return explicit.expanduser()
    env_override = os.environ.get("XRA1N_SERIAL_DEVICE")
    if env_override:
        return Path(env_override).expanduser()
    if IS_MACOS:
        candidates = serial_candidates(dev_dir)
        if len(candidates) == 1:
            return candidates[0]
        if not candidates:
            raise RuntimeError(
                "no macOS USB serial device found (/dev/cu.usbmodem* or /dev/cu.usbserial*); "
                "connect DCSD or pass --serial-device / set XRA1N_SERIAL_DEVICE"
            )
        listed = ", ".join(str(path) for path in candidates)
        raise RuntimeError(
            f"multiple macOS USB serial devices found ({listed}); "
            "select one with --serial-device or XRA1N_SERIAL_DEVICE"
        )
    return dev_dir / "ttyACM0"


def tar_extract_env() -> dict[str, str]:
    """Environment for tar extraction without macOS AppleDouble noise."""
    env = os.environ.copy()
    if IS_MACOS:
        env["COPYFILE_DISABLE"] = "1"
    return env


def tar_create_command(source: Path) -> tuple[list[str], dict[str, str]]:
    """Build a tar creation command that strips macOS xattrs/AppleDouble files."""
    env = tar_extract_env()
    if IS_MACOS:
        return (
            [
                "tar",
                "--no-mac-metadata",
                "--no-xattrs",
                "-C",
                str(source),
                "-cpf",
                "-",
                ".",
            ],
            env,
        )
    return (["tar", "-C", str(source), "-cpf", "-", "."], env)


def find_libusb() -> str | None:
    """Locate libusb-1.0 on macOS (Homebrew/MacPorts) or via ctypes fallback."""
    override = os.environ.get("XRA1N_LIBUSB")
    if override and Path(override).is_file():
        return override
    if IS_MACOS:
        for candidate in LIBUSB_CANDIDATES:
            if Path(candidate).is_file():
                return candidate
    return ctypes.util.find_library("usb-1.0")
