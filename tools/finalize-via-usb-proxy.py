#!/usr/bin/env python3
"""Run xra1n-finalize.py --apply routing iPhone APT traffic through Mac over USB SSH.

Useful when the iPhone's Wi-Fi cannot download Procursus packages cleanly (e.g.
Cloudflare DPI stalls) while the Mac has a working VPN connection. Installs a
temporary APT proxy drop-in (/var/jb/etc/apt/apt.conf.d/99xra1n-usb-proxy),
tunnels HTTP/HTTPS CONNECT over the exact same USB SSH session via `-R`, and
always removes the temporary APT drop-in on exit.
"""

from __future__ import annotations

import argparse
import os
import select
import socket
import subprocess
import sys
import threading
import urllib.request
from pathlib import Path


ROOT = Path(__file__).resolve().parents[1]
SSH = ROOT / "tools/ssh-normal.sh"
FINALIZER = ROOT / "tools/xra1n-finalize.py"
REMOTE_PROXY_PORT = 18899
REMOTE_APT_CONF = "/var/jb/etc/apt/apt.conf.d/99xra1n-usb-proxy"
PROCURSUS_PROBE_URL = "https://apt.procurs.us/dists/1900/main/binary-iphoneos-arm64/Packages.zst"


class LoopbackConnectProxy:
    """Minimal loopback-only HTTP/HTTPS CONNECT proxy using Python stdlib."""

    def __init__(self) -> None:
        self._server = socket.socket(socket.AF_INET, socket.SOCK_STREAM)
        self._server.setsockopt(socket.SOL_SOCKET, socket.SO_REUSEADDR, 1)
        self._server.bind(("127.0.0.1", 0))
        self._server.listen(32)
        self._server.settimeout(0.5)
        self.port: int = self._server.getsockname()[1]
        self._stop = threading.Event()
        self._thread = threading.Thread(target=self._accept_loop, daemon=True)

    def start(self) -> None:
        self._thread.start()

    def stop(self) -> None:
        self._stop.set()
        try:
            self._server.close()
        except OSError:
            pass
        self._thread.join(timeout=2)

    def _accept_loop(self) -> None:
        while not self._stop.is_set():
            try:
                client, _ = self._server.accept()
            except socket.timeout:
                continue
            except OSError:
                break
            threading.Thread(target=self._handle, args=(client,), daemon=True).start()

    def _handle(self, client: socket.socket) -> None:
        upstream: socket.socket | None = None
        try:
            client.settimeout(15)
            request = b""
            while b"\r\n\r\n" not in request and len(request) < 65536:
                chunk = client.recv(4096)
                if not chunk:
                    return
                request += chunk
            head, _, tail = request.partition(b"\r\n\r\n")
            first_line = head.split(b"\r\n", 1)[0].decode("latin-1", "replace")
            parts = first_line.split()
            if len(parts) < 3:
                client.sendall(b"HTTP/1.1 400 Bad Request\r\n\r\n")
                return
            method, target, version = parts[0], parts[1], parts[2]
            if method == "CONNECT":
                host, _, port_s = target.rpartition(":")
                port = int(port_s) if port_s.isdigit() else 443
                upstream = socket.create_connection((host.strip("[]"), port), timeout=15)
                client.sendall(b"HTTP/1.1 200 Connection Established\r\n\r\n")
                if tail:
                    upstream.sendall(tail)
            else:
                # Plain HTTP proxy request: http://host[:port]/path
                rest = target.removeprefix("http://")
                hostport, sep, path = rest.partition("/")
                path = "/" + path if sep else "/"
                if ":" in hostport:
                    host, port_s = hostport.rsplit(":", 1)
                    port = int(port_s)
                else:
                    host, port = hostport, 80
                upstream = socket.create_connection((host, port), timeout=15)
                lines = head.split(b"\r\n")
                lines[0] = f"{method} {path} {version}".encode("latin-1")
                rebuilt = b"\r\n".join(lines) + b"\r\n\r\n" + tail
                upstream.sendall(rebuilt)

            client.settimeout(None)
            upstream.settimeout(None)
            sockets = [client, upstream]
            while True:
                readable, _, _ = select.select(sockets, [], [], 30)
                if not readable:
                    break
                for sock in readable:
                    other = upstream if sock is client else client
                    data = sock.recv(65536)
                    if not data:
                        return
                    other.sendall(data)
        except OSError:
            try:
                client.sendall(b"HTTP/1.1 502 Bad Gateway\r\n\r\n")
            except OSError:
                pass
        finally:
            for sock in (upstream, client):
                if sock is not None:
                    try:
                        sock.close()
                    except OSError:
                        pass


def verify_mac_procursus() -> None:
    print(f"[*] checking Mac connectivity to {PROCURSUS_PROBE_URL}", flush=True)
    req = urllib.request.Request(PROCURSUS_PROBE_URL, headers={"User-Agent": "curl/8.0"})
    with urllib.request.urlopen(req, timeout=15) as response:
        data = response.read()
    if len(data) < 100_000:
        raise RuntimeError(f"unexpectedly small Procursus response on Mac ({len(data)} bytes)")
    print(f"[+] Mac downloaded full Procursus index ({len(data)} bytes)", flush=True)


def run_ssh(command: str) -> None:
    subprocess.run([str(SSH), command], check=True)


def main() -> int:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--newterm-root", action="store_true", help="forward --newterm-root to xra1n-finalize.py")
    parser.add_argument("--skip-probe", action="store_true", help="skip Mac-side Procursus preflight download")
    args = parser.parse_args()

    if not args.skip_probe:
        verify_mac_procursus()

    proxy = LoopbackConnectProxy()
    proxy.start()
    print(f"[+] Mac loopback proxy listening on 127.0.0.1:{proxy.port}", flush=True)

    apt_conf = (
        f'Acquire::http::Proxy "http://127.0.0.1:{REMOTE_PROXY_PORT}/";\n'
        f'Acquire::https::Proxy "http://127.0.0.1:{REMOTE_PROXY_PORT}/";\n'
    )
    rpath = "export PATH=/var/jb/usr/bin:/var/jb/bin:/var/jb/usr/sbin:/var/jb/sbin:/usr/bin:/bin:/usr/sbin:/sbin"
    try:
        print(f"[*] installing temporary APT proxy config: {REMOTE_APT_CONF}", flush=True)
        run_ssh(
            f"{rpath}; mkdir -p /var/jb/etc/apt/apt.conf.d && "
            f"printf '%s' '{apt_conf}' > {REMOTE_APT_CONF} && chmod 0644 {REMOTE_APT_CONF}"
        )
        env = os.environ.copy()
        env["XRA1N_REVERSE_PROXY"] = f"127.0.0.1:{REMOTE_PROXY_PORT}:127.0.0.1:{proxy.port}"
        cmd = [sys.executable, str(FINALIZER), "--apply"]
        if args.newterm_root:
            cmd.append("--newterm-root")
        print("[*] running xra1n-finalize.py --apply via USB reverse proxy", flush=True)
        result = subprocess.run(cmd, env=env, check=False)
        if result.returncode != 0:
            return result.returncode
    finally:
        print(f"[*] removing temporary APT proxy config: {REMOTE_APT_CONF}", flush=True)
        subprocess.run([str(SSH), f"{rpath}; rm -f {REMOTE_APT_CONF}"], check=False)
        proxy.stop()

    check_cmd = [sys.executable, str(FINALIZER), "--check"]
    if args.newterm_root:
        check_cmd.append("--newterm-root")
    return subprocess.run(check_cmd, check=False).returncode


if __name__ == "__main__":
    try:
        raise SystemExit(main())
    except (OSError, RuntimeError) as error:
        raise SystemExit(f"[!] {error}") from error
