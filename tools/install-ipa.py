#!/usr/bin/env python3
"""Directly ad-hoc sign and install an .ipa onto XRa1n XR over USB SSH.

Unpacks Payload/<Name>.app locally on macOS, signs every Mach-O (frameworks,
dylibs, app extensions, and the main executable) with Procursus `ldid -Cadhoc`,
preserves existing entitlements while ensuring `container-required` for apps
registered under /var/jb/Applications/, verifies every Mach-O CodeDirectory,
streams the bundle over USB SSH without macOS metadata/xattrs, and registers
it with `uicache -p`.
"""

from __future__ import annotations

import argparse
from concurrent.futures import ThreadPoolExecutor
import os
import plistlib
import shlex
import shutil
import stat
import struct
import subprocess
import sys
import tempfile
import urllib.request
import zipfile
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
if str(ROOT) not in sys.path:
    sys.path.insert(0, str(ROOT))

import host_platform  # noqa: E402
from host_tools import configure as configure_host_tools  # noqa: E402


SSH = ROOT / "tools/ssh-normal.sh"
VERIFY_SIG = ROOT / "verify_userland_signature.py"
LOCAL_LDID = ROOT / "work/offline-finalize/ldid_macosx_arm64"
LDID_MAC_URL = "https://github.com/ProcursusTeam/ldid/releases/download/v2.1.5-procursus7/ldid_macosx_arm64"
MACHO_MAGICS = {
    b"\xcf\xfa\xed\xfe",  # MH_MAGIC_64
    b"\xce\xfa\xed\xfe",  # MH_MAGIC
    b"\xca\xfe\xba\xbe",  # FAT_MAGIC
    b"\xca\xfe\xba\xbf",  # FAT_MAGIC_64
}
REMOTE_PATH = (
    "export PATH=/var/jb/usr/bin:/var/jb/bin:/var/jb/usr/sbin:/var/jb/sbin:"
    "/usr/bin:/bin:/usr/sbin:/sbin"
)


def resolve_ldid() -> Path:
    if LOCAL_LDID.is_file() and os.access(LOCAL_LDID, os.X_OK):
        return LOCAL_LDID
    found = shutil.which("ldid")
    if found:
        return Path(found)
    LOCAL_LDID.parent.mkdir(parents=True, exist_ok=True)
    print(f"[*] downloading Procursus ldid for macOS -> {LOCAL_LDID}", flush=True)
    req = urllib.request.Request(LDID_MAC_URL, headers={"User-Agent": "XRa1n-install-ipa/1"})
    with urllib.request.urlopen(req, timeout=60) as resp:
        LOCAL_LDID.write_bytes(resp.read())
    LOCAL_LDID.chmod(0o755)
    return LOCAL_LDID


def is_macho(path: Path) -> bool:
    if path.is_symlink() or not path.is_file():
        return False
    try:
        with path.open("rb") as f:
            head = f.read(8)
    except OSError:
        return False
    if len(head) < 4:
        return False
    magic = head[:4]
    if magic in (b"\xcf\xfa\xed\xfe", b"\xce\xfa\xed\xfe"):
        return True
    if magic in (b"\xca\xfe\xba\xbe", b"\xca\xfe\xba\xbf") and len(head) == 8:
        # Distinguish Fat Mach-O (nfat_arch 1..20) from Java .class files (major version >= 45).
        nfat = struct.unpack_from(">I", head, 4)[0]
        return 1 <= nfat <= 20
    return False


def safe_extract_ipa(ipa_path: Path, dest: Path) -> Path:
    """Extract Payload/<Name>.app safely, rejecting path traversal."""
    dest_resolved = dest.resolve()
    with zipfile.ZipFile(ipa_path) as zf:
        app_dirs = sorted(
            {
                parts[1]
                for name in zf.namelist()
                if len(parts := name.split("/")) >= 2
                and parts[0] == "Payload"
                and parts[1].endswith(".app")
            }
        )
        if len(app_dirs) != 1:
            raise RuntimeError(f"expected exactly one Payload/*.app in {ipa_path.name}, found {app_dirs!r}")
        app_name = app_dirs[0]
        prefix = f"Payload/{app_name}/"

        for info in zf.infolist():
            if not info.filename.startswith(prefix):
                continue
            rel = info.filename[len("Payload/"):]
            if not rel or rel.endswith("/"):
                target_dir = (dest_resolved / rel).resolve()
                if not target_dir.is_relative_to(dest_resolved):
                    raise RuntimeError(f"unsafe zip path: {info.filename}")
                target_dir.mkdir(parents=True, exist_ok=True)
                continue
            target = (dest_resolved / rel).resolve()
            if not target.is_relative_to(dest_resolved):
                raise RuntimeError(f"unsafe zip path: {info.filename}")
            target.parent.mkdir(parents=True, exist_ok=True)

            unix_mode = info.external_attr >> 16
            if stat.S_ISLNK(unix_mode):
                link_target = zf.read(info).decode("utf-8")
                if target.exists() or target.is_symlink():
                    target.unlink()
                os.symlink(link_target, target)
            else:
                with zf.open(info) as src, target.open("wb") as dst:
                    shutil.copyfileobj(src, dst, 1024 * 1024)
                if unix_mode & 0o777:
                    os.chmod(target, unix_mode & 0o777)

    app_dir = dest_resolved / app_name
    if not (app_dir / "Info.plist").is_file():
        raise RuntimeError(f"extracted bundle missing Info.plist: {app_dir}")
    return app_dir


def bundle_executables(app_dir: Path) -> dict[Path, str]:
    """Return {executable_path: CFBundleIdentifier} for the app and all nested .appex/.app bundles."""
    result: dict[Path, str] = {}
    for info_plist in sorted(app_dir.rglob("Info.plist")):
        parent = info_plist.parent
        if parent.suffix not in {".app", ".appex"}:
            continue
        try:
            info = plistlib.loads(info_plist.read_bytes())
        except Exception:
            continue
        exe_name = info.get("CFBundleExecutable")
        bundle_id = info.get("CFBundleIdentifier")
        if isinstance(exe_name, str) and exe_name:
            exe_path = parent / exe_name
            if exe_path.is_file() and not exe_path.is_symlink():
                result[exe_path.resolve()] = str(bundle_id or parent.stem)
    return result


def prepare_entitlements(ldid: Path, binary: Path, bundle_id: str, *, no_sandbox: bool = False) -> bytes:
    """Preserve original entitlements and ensure valid container entitlement for /var/jb/Applications."""
    raw = subprocess.run([str(ldid), "-e", str(binary)], capture_output=True, check=False).stdout
    ents: dict[str, object] = {}
    if raw.strip():
        try:
            parsed = plistlib.loads(raw)
            if isinstance(parsed, dict):
                ents = parsed
        except Exception:
            ents = {}

    if no_sandbox:
        ents["platform-application"] = True
        ents["com.apple.private.security.no-sandbox"] = True
        ents["com.apple.private.security.no-container"] = True
        ents["com.apple.private.security.container-required"] = False
    else:
        if "application-identifier" not in ents:
            team = ents.get("com.apple.developer.team-identifier")
            prefix = team if isinstance(team, str) and team else "0000000000"
            ents["application-identifier"] = f"{prefix}.{bundle_id}"
        if not ents.get("com.apple.private.security.no-container"):
            ents.setdefault("com.apple.private.security.container-required", bundle_id)

    return plistlib.dumps(ents, fmt=plistlib.FMT_XML)


def sign_bundle(app_dir: Path, ldid: Path, *, no_sandbox: bool = False) -> list[Path]:
    """Ad-hoc sign all Mach-Os inside `app_dir` (libraries first, executables last)."""
    # Remove stale App Store / developer signatures & provisioning profiles.
    for stale in list(app_dir.rglob("embedded.mobileprovision")) + list(app_dir.rglob("_CodeSignature")):
        if stale.is_dir():
            shutil.rmtree(stale)
        elif stale.exists():
            stale.unlink()

    exes = bundle_executables(app_dir)
    all_machos = sorted(
        (p.resolve() for p in app_dir.rglob("*") if is_macho(p)),
        key=lambda p: len(p.parts),
        reverse=True,
    )
    libs = [p for p in all_machos if p not in exes]
    ordered_exes = [p for p in all_machos if p in exes]

    print(f"[*] signing {len(libs)} libraries and {len(ordered_exes)} executables with ldid...", flush=True)
    with tempfile.TemporaryDirectory(prefix="xra1n-ents-") as tmp:
        tmp_dir = Path(tmp)

        def sign_lib(lib: Path) -> None:
            lib.chmod(lib.stat().st_mode | 0o755)
            subprocess.run([str(ldid), "-S", "-Cadhoc", f"-I{lib.name}", str(lib)], check=True)

        if len(libs) > 1:
            with ThreadPoolExecutor(max_workers=min(6, len(libs))) as pool:
                list(pool.map(sign_lib, libs))
        else:
            for lib in libs:
                sign_lib(lib)

        for idx, exe in enumerate(ordered_exes):
            exe.chmod(exe.stat().st_mode | 0o755)
            bundle_id = exes[exe]
            ents_xml = prepare_entitlements(ldid, exe, bundle_id, no_sandbox=no_sandbox)
            ents_file = tmp_dir / f"ents-{idx}.plist"
            ents_file.write_bytes(ents_xml)
            subprocess.run(
                [str(ldid), f"-S{ents_file}", "-Cadhoc", f"-I{bundle_id}", str(exe)],
                check=True,
            )

    if all_machos:
        print(f"[*] verifying CodeDirectory page hashes ({len(all_machos)} binaries)...", flush=True)
        subprocess.run([sys.executable, str(VERIFY_SIG), *(str(p) for p in all_machos)], check=True)
    return all_machos


def install_app_over_usb(app_dir: Path, *, respring: bool = False) -> None:
    app_name = app_dir.name
    q_name = shlex.quote(app_name)
    stage_parent = f"/var/jb/Applications/.xra1n-stage-{os.getpid()}"
    target = f"/var/jb/Applications/{app_name}"
    q_stage = shlex.quote(stage_parent)
    q_target = shlex.quote(target)

    total_bytes = sum(p.stat().st_size for p in app_dir.rglob("*") if p.is_file() and not p.is_symlink())
    size_mb = total_bytes / (1024 * 1024)
    print(f"[*] streaming {app_name} ({size_mb:.1f} MB) and registering on XR over USB SSH...", flush=True)
    tar_cmd, tar_env = host_platform.tar_create_command(app_dir.parent)
    # Replace trailing "." with just the specific app directory name.
    tar_cmd[-1] = app_name

    tar_proc = subprocess.Popen(tar_cmd, stdout=subprocess.PIPE, env=tar_env)
    assert tar_proc.stdout is not None
    remote_cmd = (
        f"{REMOTE_PATH}; set -eu; "
        f"rm -rf {q_stage}; mkdir -p {q_stage} /var/jb/Applications; "
        f"tar -xpf - -C {q_stage}; "
        f"test -d {q_stage}/{q_name}; "
        f"chown -R 0:0 {q_stage}/{q_name}; "
        f"rm -rf {q_target}; "
        f"mv {q_stage}/{q_name} {q_target}; "
        f"rm -rf {q_stage}; "
        f"echo '[*] registering bundle with uicache...'; "
        f"uicache -p {q_target}; "
        f"killall -9 iconservicesagent 2>/dev/null || true"
    )
    if respring:
        remote_cmd += "; sbreload || killall -9 SpringBoard 2>/dev/null || true"
    ssh_res = subprocess.run([str(SSH), remote_cmd], stdin=tar_proc.stdout, check=False)
    tar_proc.stdout.close()
    tar_rc = tar_proc.wait()
    if tar_rc != 0 or ssh_res.returncode != 0:
        raise RuntimeError(f"transfer/register failed (tar rc={tar_rc}, ssh rc={ssh_res.returncode})")

    print(f"[+] installed and registered: {target}", flush=True)


def uninstall_app(app_name: str) -> None:
    if not app_name.endswith(".app") or "/" in app_name or ".." in app_name:
        raise RuntimeError(f"invalid app bundle name (expected Name.app): {app_name}")
    target = f"/var/jb/Applications/{app_name}"
    q_target = shlex.quote(target)
    cmd = (
        f"{REMOTE_PATH}; set -eu; "
        f"test -d {q_target} || {{ echo '[!] not found: {target}' >&2; exit 1; }}; "
        f"uicache -u {q_target} || true; "
        f"rm -rf {q_target}; "
        f"killall -9 iconservicesagent 2>/dev/null || true; "
        f"echo '[+] removed {target}'"
    )
    subprocess.run([str(SSH), cmd], check=True)


def list_apps() -> None:
    cmd = f"{REMOTE_PATH}; ls -1d /var/jb/Applications/*.app 2>/dev/null || true"
    subprocess.run([str(SSH), cmd], check=True)


def main() -> int:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("ipa", nargs="?", type=Path, help="path to .ipa file to sign and install")
    parser.add_argument("--dry-run", action="store_true", help="extract, sign, and verify locally without touching iPhone")
    parser.add_argument("--no-sandbox", action="store_true", help="sign main/extension executables unsandboxed (for jailbreak tools)")
    parser.add_argument("--respring", action="store_true", help="trigger sbreload after registration")
    parser.add_argument("--uninstall", metavar="APP.app", help="unregister and delete /var/jb/Applications/APP.app")
    parser.add_argument("--list", action="store_true", help="list installed apps in /var/jb/Applications")
    args = parser.parse_args()

    configure_host_tools()

    if args.list:
        list_apps()
        return 0
    if args.uninstall:
        uninstall_app(args.uninstall)
        return 0
    if args.ipa is None:
        parser.error("provide an .ipa path, --list, or --uninstall APP.app")

    ipa_path = args.ipa.expanduser().resolve()
    if not ipa_path.is_file():
        raise RuntimeError(f"IPA not found: {ipa_path}")

    ldid = resolve_ldid()
    with tempfile.TemporaryDirectory(prefix="xra1n-ipa-") as tmp:
        app_dir = safe_extract_ipa(ipa_path, Path(tmp))
        info = plistlib.loads((app_dir / "Info.plist").read_bytes())
        print(
            f"[+] unpacked {app_dir.name} ({info.get('CFBundleIdentifier', '?')} "
            f"v{info.get('CFBundleShortVersionString', '?')})",
            flush=True,
        )
        signed = sign_bundle(app_dir, ldid, no_sandbox=args.no_sandbox)
        print(f"[+] ad-hoc signed and verified {len(signed)} Mach-O binary/libraries", flush=True)
        if args.dry_run:
            print("[+] dry-run complete; no device writes", flush=True)
            return 0
        install_app_over_usb(app_dir, respring=args.respring)
    return 0


if __name__ == "__main__":
    try:
        raise SystemExit(main())
    except (OSError, RuntimeError, subprocess.CalledProcessError, zipfile.BadZipFile) as error:
        raise SystemExit(f"[!] {error}") from error
