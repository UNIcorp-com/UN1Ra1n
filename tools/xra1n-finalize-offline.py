#!/usr/bin/env python3
"""Offline/VPN-free Procursus finalization helper for XRa1n on macOS.

When apt.procurs.us (Cloudflare) is unreachable or throttled on the iPhone,
this script builds/verifies the three minimal Debian packages required so
`apt-get check` and `ldid=2.1.5-procursus7` are satisfied completely offline
using official GitHub releases (Sileo/Sileo + ProcursusTeam/ldid) plus a
virtual libkrw0-plugin provider, installs them over USB SSH, and then runs
the unmodified `tools/xra1n-finalize.py --apply` and `--check`.
"""

from __future__ import annotations

import argparse
import base64
import hashlib
import io
import os
import subprocess
import sys
import tarfile
import tempfile
import urllib.request
from pathlib import Path


ROOT = Path(__file__).resolve().parents[1]
WORK = ROOT / "work/offline-finalize"
SSH = ROOT / "tools/ssh-normal.sh"
FINALIZER = ROOT / "tools/xra1n-finalize.py"
VERIFY_SIG = ROOT / "verify_userland_signature.py"

SILEO_DEB_NAME = "org.coolstar.sileo_2.5.1_iphoneos-arm64.deb"
SILEO_URL = f"https://github.com/Sileo/Sileo/releases/download/2.5.1/{SILEO_DEB_NAME}"
SILEO_DEB_SHA256 = "8e3c90e5a7d32f4ca207a0ac30d3cfa8a13dca86a2b4e11cb3f9e5c68d7bc97a"

LDID_IOS_URL = "https://github.com/ProcursusTeam/ldid/releases/download/v2.1.5-procursus7/ldid_iphoneos_arm64"
LDID_MAC_URL = "https://github.com/ProcursusTeam/ldid/releases/download/v2.1.5-procursus7/ldid_macosx_arm64"
LDID_DEB_NAME = "ldid_2.1.5-procursus7_iphoneos-arm64.deb"
LIBKRW_DUMMY_DEB_NAME = "libkrw0-dummy_1.0_iphoneos-arm64.deb"


def sha256_bytes(data: bytes) -> str:
    return hashlib.sha256(data).hexdigest()


def sha256_file(path: Path) -> str:
    h = hashlib.sha256()
    with path.open("rb") as f:
        for chunk in iter(lambda: f.read(1024 * 1024), b""):
            h.update(chunk)
    return h.hexdigest()


def download_if_missing(url: str, dest: Path) -> Path:
    dest.parent.mkdir(parents=True, exist_ok=True)
    if dest.is_file() and dest.stat().st_size > 0:
        return dest
    print(f"[*] downloading {url}", flush=True)
    req = urllib.request.Request(url, headers={"User-Agent": "XRa1n-offline-finalize/1"})
    fd, tmp = tempfile.mkstemp(prefix=f".{dest.name}.", dir=dest.parent)
    try:
        with os.fdopen(fd, "wb") as out, urllib.request.urlopen(req, timeout=60) as resp:
            while chunk := resp.read(262144):
                out.write(chunk)
        os.replace(tmp, dest)
    finally:
        if os.path.exists(tmp):
            os.unlink(tmp)
    return dest


def _ar_member(name: str, payload: bytes) -> bytes:
    header = (
        f"{name:<16}"
        f"{'0':<12}"
        f"{'0':<6}"
        f"{'0':<6}"
        f"{'100644':<8}"
        f"{len(payload):<10}"
        "`\n"
    ).encode("ascii")
    assert len(header) == 60
    pad = b"\n" if len(payload) % 2 == 1 else b""
    return header + payload + pad


def _tar_gz_bytes(entries: list[tuple[str, bytes | None, int]]) -> bytes:
    """Create a deterministic root-owned GNU tar.gz without macOS metadata."""
    buf = io.BytesIO()
    with tarfile.open(fileobj=buf, mode="w:gz", format=tarfile.GNU_FORMAT) as tf:
        for path, data, mode in entries:
            info = tarfile.TarInfo(name=path)
            info.uid = 0
            info.gid = 0
            info.uname = "root"
            info.gname = "wheel"
            info.mtime = 0
            info.mode = mode
            if data is None:
                info.type = tarfile.DIRTYPE
                info.size = 0
                tf.addfile(info)
            else:
                info.type = tarfile.REGTYPE
                info.size = len(data)
                tf.addfile(info, io.BytesIO(data))
    return buf.getvalue()


def build_deb(control_text: str, data_entries: list[tuple[str, bytes | None, int]]) -> bytes:
    debian_binary = b"2.0\n"
    control_tar = _tar_gz_bytes([("./control", control_text.encode("utf-8"), 0o644)])
    data_tar = _tar_gz_bytes(data_entries)
    return (
        b"!<arch>\n"
        + _ar_member("debian-binary", debian_binary)
        + _ar_member("control.tar.gz", control_tar)
        + _ar_member("data.tar.gz", data_tar)
    )


def prepare_local_debs(work_dir: Path = WORK) -> dict[str, Path]:
    work_dir.mkdir(parents=True, exist_ok=True)

    # 1. Official Sileo 2.5.1 rootless deb (satisfies Procursus `essential`).
    sileo_deb = download_if_missing(SILEO_URL, work_dir / SILEO_DEB_NAME)
    if sileo_deb.read_bytes()[:8] != b"!<arch>\n" or sha256_file(sileo_deb) != SILEO_DEB_SHA256:
        raise RuntimeError(f"invalid or hash-mismatched Sileo deb archive: {sileo_deb}")

    # 2. Official Procursus ldid 2.1.5-procursus7 (statically linked Mach-O arm64, ad-hoc signed).
    ldid_ios = download_if_missing(LDID_IOS_URL, work_dir / "ldid_iphoneos_arm64")
    ldid_mac = download_if_missing(LDID_MAC_URL, work_dir / "ldid_macosx_arm64")
    ldid_mac.chmod(0o755)

    # Ensure ldid_iphoneos_arm64 carries a valid ad-hoc CodeDirectory for iOS TXM/AMFI.
    sig_check = subprocess.run(
        [sys.executable, str(VERIFY_SIG), str(ldid_ios)],
        capture_output=True,
        text=True,
        check=False,
    )
    if sig_check.returncode != 0:
        subprocess.run([str(ldid_mac), "-S", "-Cadhoc", "-Ildid", str(ldid_ios)], check=True)
        subprocess.run([sys.executable, str(VERIFY_SIG), str(ldid_ios)], check=True)

    ldid_bytes = ldid_ios.read_bytes()
    ldid_control = (
        "Package: ldid\n"
        "Version: 2.1.5-procursus7\n"
        "Architecture: iphoneos-arm64\n"
        "Maintainer: Procursus Team <support@procurs.us>\n"
        "Section: Development\n"
        "Priority: optional\n"
        "Author: Jay Freeman (saurik) <saurik@saurik.com>\n"
        f"Installed-Size: {(len(ldid_bytes) + 1023) // 1024}\n"
        "Description: pseudo-codesign Mach-O files (static Procursus GitHub release)\n"
    )
    ldid_deb_bytes = build_deb(
        ldid_control,
        [
            ("./", None, 0o755),
            ("./var/", None, 0o755),
            ("./var/jb/", None, 0o755),
            ("./var/jb/usr/", None, 0o755),
            ("./var/jb/usr/bin/", None, 0o755),
            ("./var/jb/usr/bin/ldid", ldid_bytes, 0o755),
        ],
    )
    ldid_deb = work_dir / LDID_DEB_NAME
    ldid_deb.write_bytes(ldid_deb_bytes)

    # 3. Minimal virtual libkrw0-plugin provider (satisfies `libkrw0` in bootstrap).
    libkrw_control = (
        "Package: libkrw0-dummy\n"
        "Version: 1.0\n"
        "Architecture: iphoneos-arm64\n"
        "Maintainer: XRa1n Local <local@xra1n>\n"
        "Provides: libkrw0-plugin\n"
        "Enhances: libkrw0\n"
        "Section: Libraries\n"
        "Priority: optional\n"
        "Installed-Size: 0\n"
        "Description: Virtual libkrw0-plugin provider for offline Procursus dependency health\n"
    )
    libkrw_deb_bytes = build_deb(libkrw_control, [("./", None, 0o755)])
    libkrw_deb = work_dir / LIBKRW_DUMMY_DEB_NAME
    libkrw_deb.write_bytes(libkrw_deb_bytes)

    result = {
        "org.coolstar.sileo": sileo_deb,
        "libkrw0-dummy": libkrw_deb,
        "ldid": ldid_deb,
    }
    for name, path in result.items():
        print(f"[+] offline deb ready: {name} -> {path} ({path.stat().st_size} bytes, sha256={sha256_file(path)})", flush=True)
    return result


def push_and_install_debs(debs: dict[str, Path]) -> None:
    """Push verified local debs to the iPhone over USB SSH and install missing ones."""
    stage = "/var/jb/var/root/xra1n-offline-debs"
    rpath = "export PATH=/var/jb/usr/bin:/var/jb/bin:/var/jb/usr/sbin:/var/jb/sbin:/usr/bin:/bin:/usr/sbin:/sbin"
    subprocess.run([str(SSH), f"{rpath}; mkdir -p {stage}"], check=True)
    try:
        for pkg, path in debs.items():
            data = path.read_bytes()
            expected = sha256_bytes(data)
            remote = f"{stage}/{path.name}"
            print(f"[*] uploading {path.name} ({len(data)} bytes) over USB SSH", flush=True)
            subprocess.run([str(SSH), f"/bin/cat > {remote}"], input=data, check=True)
            subprocess.run(
                [
                    str(SSH),
                    f'{rpath}; got=$(sha256sum {remote} | cut -d" " -f1); '
                    f'[ "$got" = "{expected}" ] || {{ echo "[!] hash mismatch: $got != {expected}" >&2; exit 1; }}',
                ],
                check=True,
            )

        install_script = f"""#!/bin/sh
set -eu
export PATH=/var/jb/usr/bin:/var/jb/bin:/var/jb/usr/sbin:/var/jb/sbin:/usr/bin:/bin:/usr/sbin:/sbin
export DEBIAN_FRONTEND=noninteractive

is_installed() {{
    dpkg-query -W -f='${{Status}}' "$1" 2>/dev/null | grep -Fq 'install ok installed'
}}

if ! is_installed org.coolstar.sileo; then
    echo '[*] installing offline org.coolstar.sileo 2.5.1'
    dpkg -i {stage}/{SILEO_DEB_NAME}
else
    echo '[=] org.coolstar.sileo already installed'
fi

if ! dpkg-query -W -f='${{Provides}} ${{Status}}\\n' '*' 2>/dev/null | grep -q 'libkrw0-plugin.*install ok installed'; then
    echo '[*] installing offline libkrw0-dummy (Provides: libkrw0-plugin)'
    dpkg -i {stage}/{LIBKRW_DUMMY_DEB_NAME}
else
    echo '[=] libkrw0-plugin provider already installed'
fi

if ! command -v ldid >/dev/null 2>&1 || [ "$(dpkg-query -W -f='${{Version}} ${{Status}}' ldid 2>/dev/null || true)" != '2.1.5-procursus7 install ok installed' ]; then
    echo '[*] installing offline ldid 2.1.5-procursus7'
    dpkg -i {stage}/{LDID_DEB_NAME}
else
    echo '[=] ldid 2.1.5-procursus7 already installed'
fi

apt-get check
command -v ldid >/dev/null
echo '[+] offline APT dependencies and ldid verified'
"""
        subprocess.run([str(SSH), "/bin/sh -s"], input=install_script.encode("utf-8"), check=True)
    finally:
        subprocess.run([str(SSH), f"{rpath}; rm -rf {stage}"], check=False)


def main() -> int:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--prepare-only", action="store_true", help="build/verify local debs without touching iPhone")
    parser.add_argument("--apply", action="store_true", help="push offline debs and run xra1n-finalize.py --apply + --check")
    parser.add_argument("--newterm-root", action="store_true", help="forward --newterm-root to xra1n-finalize.py")
    args = parser.parse_args()

    debs = prepare_local_debs()
    if args.prepare_only or not args.apply:
        print("[+] local offline packages ready; connect unlocked XR and run with --apply", flush=True)
        return 0

    push_and_install_debs(debs)

    apply_cmd = [sys.executable, str(FINALIZER), "--apply"]
    check_cmd = [sys.executable, str(FINALIZER), "--check"]
    if args.newterm_root:
        apply_cmd.append("--newterm-root")
        check_cmd.append("--newterm-root")

    rc = subprocess.run(apply_cmd, check=False).returncode
    if rc != 0:
        return rc
    return subprocess.run(check_cmd, check=False).returncode


if __name__ == "__main__":
    try:
        raise SystemExit(main())
    except (OSError, RuntimeError, subprocess.CalledProcessError) as error:
        raise SystemExit(f"[!] {error}") from error
