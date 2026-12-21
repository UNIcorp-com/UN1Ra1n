"""Resolve and verify XRa1n host tools for macOS (Darwin) and Linux."""

from __future__ import annotations

import argparse
import hashlib
import os
import platform
import re
import shutil
import subprocess
import sys
from pathlib import Path

from host_platform import (
    HOMEBREW_BIN_DIRS,
    IS_MACOS,
    MACOS_SYSTEM_BIN_DIRS,
    ensure_usbmuxd_ready,
    find_libusb,
)


ROOT = Path(__file__).resolve().parent
CA_BUNDLE_SHA256 = "0fbf5cc4030cc5157dc1d7bf6e38660664794898bff8fd9ea6b2ae441a8ce22c"

LINUX_BUNDLE = ROOT / "tools/host/linux-aarch64"
LINUX_EXPECTED_SHA256 = {
    "usbliter8ctl": "84c1b6eff46a5553d5f5132b0f2cd66aeb72cdbda3b5fbb66a18d4b4b91387ba",
    "img4": "ec899dd643de63f4e54adf431c517ff9dd949130235731f8dd20a33eaf02d1ea",
    "idevicerestore": "84c5bfd2449361ec9614e25ad353667687b7362dcf13f33b222b38b41aa1bda9",
    "irecovery": "3024f85c99bf29c581bde40c7b9f873dbdd04234bdf40113043f33437d307285",
    "iproxy": "d8a9098d47b9b0e4bc70034bc0a84d5ecb6dd3706ccac8c41cbf3c1d4e8043a8",
    "usbmuxd": "2e29f051c6ef33497fb6cdd4659622b4787cf17cff6899502a0016e3f6061ce3",
    "sshpass": "f67dc2e9079a4df30c505a6049b230d21d2785e5e98698aa08beac74dd23b516",
    "idevice_id": "a3c4c5d1fdd2d2dbd5a60502d60d9c8143c50266dfd9c1703408d76acd3f77a8",
    "idevicepair": "1622cfe7028940a929f07c8bf1d4026db78000656e0e2f20299b59edd56e8d3f",
    "apple-tss-ca-bundle.pem": CA_BUNDLE_SHA256,
    "lib/libirecovery-1.0.so.5.1.2": "8f661ef8c8515479c0623b1152642353e90b10bb9a31c3b0b330dac89e8f107d",
}

DARWIN_BUNDLED_TOOLS = ("usbliter8ctl", "img4", "idevicerestore")
DARWIN_SYSTEM_TOOLS = ("irecovery", "iproxy", "idevice_id", "idevicepair", "sshpass")
DARWIN_REQUIRED_UTILITIES = ("zstd", "ssh", "ssh-keygen", "tar", "ioreg")
KNOWN_TOOLS = frozenset({
    "usbliter8ctl",
    "img4",
    "idevicerestore",
    "irecovery",
    "iproxy",
    "usbmuxd",
    "sshpass",
    "idevice_id",
    "idevicepair",
})


def default_bundle_path() -> Path:
    if IS_MACOS:
        return ROOT / "tools/host" / f"darwin-{platform.machine()}"
    return LINUX_BUNDLE


BUNDLE = default_bundle_path()
EXPECTED_SHA256 = LINUX_EXPECTED_SHA256


def bundle_dir() -> Path | None:
    override = os.environ.get("XRA1N_TOOLS_DIR")
    if override:
        directory = Path(override).expanduser().resolve()
        if not directory.is_dir():
            raise RuntimeError(f"XRA1N_TOOLS_DIR is not a directory: {directory}")
        return directory
    return BUNDLE if BUNDLE.is_dir() else None


def sha256(path: Path) -> str:
    digest = hashlib.sha256()
    with path.open("rb") as stream:
        for block in iter(lambda: stream.read(1024 * 1024), b""):
            digest.update(block)
    return digest.hexdigest()


def is_elf_binary(path: Path) -> bool:
    try:
        with path.open("rb") as stream:
            return stream.read(4) == b"\x7fELF"
    except OSError:
        return False


def parse_sha256sums(manifest: Path) -> dict[str, str]:
    if not manifest.is_file() or manifest.is_symlink():
        raise RuntimeError(f"missing host-tool SHA256SUMS manifest: {manifest}")
    entries: dict[str, str] = {}
    for line in manifest.read_text(encoding="utf-8").splitlines():
        stripped = line.strip()
        if not stripped or stripped.startswith("#"):
            continue
        match = re.fullmatch(r"([0-9a-fA-F]{64})\s+\*?(.+)", stripped)
        if not match:
            raise RuntimeError(f"invalid SHA256SUMS line in {manifest}: {line!r}")
        digest_hex, name = match.group(1).lower(), match.group(2).strip()
        if not name or name.startswith("/") or ".." in Path(name).parts or name in entries:
            raise RuntimeError(f"invalid or duplicate entry in {manifest}: {name!r}")
        entries[name] = digest_hex
    if not entries:
        raise RuntimeError(f"empty SHA256SUMS manifest: {manifest}")
    return entries


def _search_path_env() -> str:
    current = os.environ.get("PATH", "")
    parts = [entry for entry in current.split(os.pathsep) if entry]
    if IS_MACOS:
        for candidate in (*HOMEBREW_BIN_DIRS, *MACOS_SYSTEM_BIN_DIRS):
            text = str(candidate)
            if candidate.is_dir() and text not in parts:
                parts.append(text)
    return os.pathsep.join(parts)


def _verify_pyusb_macos() -> None:
    try:
        import usb.backend.libusb1  # type: ignore[import-untyped]
    except ImportError as error:
        raise RuntimeError(
            "pyusb is required for usbliter8ctl on macOS (install via: pip3 install pyusb)"
        ) from error
    lib_path = find_libusb()
    backend = (
        usb.backend.libusb1.get_backend(find_library=lambda _name: lib_path)
        if lib_path
        else usb.backend.libusb1.get_backend()
    )
    if backend is None:
        raise RuntimeError(
            "pyusb could not load libusb-1.0 on macOS (install via: brew install libusb)"
        )


def _verify_darwin_bundle(directory: Path) -> Path:
    manifest = parse_sha256sums(directory / "SHA256SUMS")
    required_bundled = (*DARWIN_BUNDLED_TOOLS, "apple-tss-ca-bundle.pem")
    for name in required_bundled:
        if name not in manifest:
            raise RuntimeError(f"macOS SHA256SUMS missing required entry: {name}")
    if manifest["apple-tss-ca-bundle.pem"] != CA_BUNDLE_SHA256:
        raise RuntimeError("Apple TSS CA bundle hash in SHA256SUMS does not match pinned CA")

    for name, expected in manifest.items():
        path = directory / name
        if not path.is_file() or path.is_symlink() or sha256(path) != expected:
            raise RuntimeError(f"missing or hash-mismatched macOS host file: {path}")
        if is_elf_binary(path):
            raise RuntimeError(f"Linux ELF binary found in macOS host bundle: {path}")
        if not name.endswith(".pem") and not name.endswith(".txt") and not os.access(path, os.X_OK):
            raise RuntimeError(f"host tool is not executable: {path}")

    ensure_usbmuxd_ready()

    search_path = _search_path_env()
    for name in DARWIN_SYSTEM_TOOLS:
        bundled = directory / name
        if bundled.is_file() and os.access(bundled, os.X_OK):
            resolved = bundled
        else:
            found = shutil.which(name, path=search_path)
            if found is None:
                raise RuntimeError(
                    f"missing macOS host tool '{name}'; install Homebrew dependencies or run ./tools/setup-macos.sh"
                )
            resolved = Path(found)
        if is_elf_binary(resolved):
            raise RuntimeError(f"Linux ELF binary resolved for '{name}' on macOS: {resolved}")

    for utility in DARWIN_REQUIRED_UTILITIES:
        if shutil.which(utility, path=search_path) is None:
            raise RuntimeError(f"missing required macOS utility '{utility}'")

    idevicerestore = directory / "idevicerestore"
    probe = subprocess.run(
        [str(idevicerestore), "--version"],
        capture_output=True,
        text=True,
        check=False,
    )
    if probe.returncode != 0:
        detail = (probe.stderr or probe.stdout).strip()
        raise RuntimeError(
            f"bundled macOS idevicerestore failed to launch ({probe.returncode}): {detail}; "
            "rebuild with ./tools/setup-macos.sh"
        )

    _verify_pyusb_macos()
    return directory


def _verify_linux_bundle(directory: Path) -> Path:
    for name, expected in LINUX_EXPECTED_SHA256.items():
        path = directory / name
        if not path.is_file() or path.is_symlink() or sha256(path) != expected:
            raise RuntimeError(f"missing or hash-mismatched host tool: {path}")
        if not name.endswith(".pem") and not name.startswith("lib/") and not os.access(path, os.X_OK):
            raise RuntimeError(f"host tool is not executable: {path}")
    link = directory / "lib/libirecovery-1.0.so.5"
    if not link.is_symlink() or os.readlink(link) != "libirecovery-1.0.so.5.1.2":
        raise RuntimeError(f"invalid bundled libirecovery SONAME link: {link}")
    return directory


def verify_bundle(directory: Path | None = None) -> Path:
    directory = directory or bundle_dir()
    if directory is None:
        hint = " (run ./tools/setup-macos.sh to build native macOS tools)" if IS_MACOS else ""
        raise RuntimeError(f"XRa1n host-tool bundle is missing: {BUNDLE}{hint}")
    if IS_MACOS:
        return _verify_darwin_bundle(directory)
    return _verify_linux_bundle(directory)


def tool(name: str) -> Path:
    if name not in KNOWN_TOOLS or "/" in name or name.endswith(".pem"):
        raise ValueError(f"unknown host tool: {name}")
    if IS_MACOS and name == "usbmuxd":
        raise RuntimeError(
            "usbmuxd is managed natively by macOS (/var/run/usbmuxd); "
            "do not invoke a standalone usbmuxd executable"
        )
    directory = bundle_dir()
    if directory is not None:
        path = directory / name
        if path.is_file() and os.access(path, os.X_OK):
            if IS_MACOS and is_elf_binary(path):
                raise RuntimeError(f"cannot execute Linux ELF binary on macOS: {path}")
            return path
        if not IS_MACOS or name in DARWIN_BUNDLED_TOOLS:
            raise RuntimeError(f"bundled host tool missing: {path}")
    found = shutil.which(name, path=_search_path_env())
    if found is None:
        raise RuntimeError(f"host tool not found: {name}")
    resolved = Path(found)
    if IS_MACOS and is_elf_binary(resolved):
        raise RuntimeError(f"cannot execute Linux ELF binary on macOS: {resolved}")
    return resolved


def ca_bundle() -> Path:
    directory = bundle_dir()
    if directory is not None:
        path = directory / "apple-tss-ca-bundle.pem"
        if path.is_file():
            return path
    linux_ca = LINUX_BUNDLE / "apple-tss-ca-bundle.pem"
    if linux_ca.is_file():
        return linux_ca
    return ROOT / ".run/apple-tss-ca-bundle.pem"


def configure() -> None:
    """Verify the selected host bundle and prepend it (plus Homebrew on macOS) to PATH."""
    directory = bundle_dir()
    if directory is not None:
        verify_bundle(directory)
        parts = [str(directory)]
        for entry in _search_path_env().split(os.pathsep):
            if entry and entry not in parts:
                parts.append(entry)
        os.environ["PATH"] = os.pathsep.join(parts)
    elif IS_MACOS:
        raise RuntimeError(
            f"macOS host-tool bundle is missing: {BUNDLE}; run ./tools/setup-macos.sh"
        )


def main() -> None:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--check", action="store_true", help="verify host tools, native usbmuxd, and TSS CA")
    parser.add_argument("--which", nargs="+", metavar="TOOL", help="print resolved paths for named host tools")
    args = parser.parse_args()
    if args.check:
        directory = verify_bundle()
        if IS_MACOS:
            manifest = parse_sha256sums(directory / "SHA256SUMS")
            print(
                f"[+] verified macOS host setup ({len(manifest)} bundled files + "
                f"{len(DARWIN_SYSTEM_TOOLS)} system tools + /var/run/usbmuxd): {directory}"
            )
        else:
            print(f"[+] verified {len(LINUX_EXPECTED_SHA256)} host files: {directory}")
    if args.which:
        for name in args.which:
            print(tool(name))


if __name__ == "__main__":
    try:
        main()
    except (OSError, RuntimeError, ValueError) as error:
        raise SystemExit(f"[!] {error}") from error
