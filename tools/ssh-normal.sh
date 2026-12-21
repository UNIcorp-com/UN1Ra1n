#!/usr/bin/env bash
# Open key-only root SSH to the normally booted XR over USB (macOS native usbmuxd or Linux).

set -euo pipefail

ROOT=$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)
KEY=${XRA1N_SSH_KEY:-"$HOME/.ssh/xra1n-xr"}
PORT=${XRA1N_SSH_PORT:-2222}
OS_NAME=$(uname -s)

die() {
    printf '[!] %s\n' "$*" >&2
    exit 1
}

python3 "$ROOT/host_tools.py" --check >/dev/null || die "host-tool verification failed"

IPROXY=$(python3 "$ROOT/host_tools.py" --which iproxy) || die "missing iproxy"
IDEVICE_ID=$(python3 "$ROOT/host_tools.py" --which idevice_id) || die "missing idevice_id"
IDEVICEPAIR=$(python3 "$ROOT/host_tools.py" --which idevicepair) || die "missing idevicepair"

[[ -f "$KEY" ]] || die "missing client key: $KEY (run the SSHRD installer first or set XRA1N_SSH_KEY)"
[[ -x "$IPROXY" && -x "$IDEVICE_ID" && -x "$IDEVICEPAIR" ]] || die "missing executable USB tools"

# Remove stale user-owned readers/proxies only.
pkill -x idevicesyslog >/dev/null 2>&1 || true
pkill -x iproxy >/dev/null 2>&1 || true

USBMUXD_PID=""
if [[ "$OS_NAME" == "Darwin" ]]; then
    # macOS owns /var/run/usbmuxd via com.apple.usbmuxd; never kill or spawn it.
    [[ -S /var/run/usbmuxd ]] || die "macOS native usbmuxd socket missing: /var/run/usbmuxd"
else
    USBMUXD=$(python3 "$ROOT/host_tools.py" --which usbmuxd) || die "missing usbmuxd"
    pkill -9 usbmuxd >/dev/null 2>&1 || true
    sleep 1
    "$USBMUXD" -pf >/tmp/xra1n-usbmuxd-normal.log 2>&1 &
    USBMUXD_PID=$!
    sleep 2
fi

UDID=$("$IDEVICE_ID" -l 2>/dev/null | head -n 1 || true)
[[ -n "$UDID" ]] || die "no normally booted iPhone visible to usbmuxd"
printf '[+] device: %s\n' "$UDID"

if ! "$IDEVICEPAIR" -u "$UDID" validate >/dev/null 2>&1; then
    "$IDEVICEPAIR" -u "$UDID" pair || die "pairing failed; unlock the phone and tap Trust"
fi

"$IPROXY" -u "$UDID" "$PORT:22" >/tmp/xra1n-iproxy-normal.log 2>&1 &
IPROXY_PID=$!
cleanup() {
    kill "$IPROXY_PID" >/dev/null 2>&1 || true
    if [[ -n "$USBMUXD_PID" ]]; then
        disown "$USBMUXD_PID" >/dev/null 2>&1 || true
    fi
}
trap cleanup EXIT INT TERM
sleep 1
kill -0 "$IPROXY_PID" 2>/dev/null || \
    die "iproxy exited; inspect /tmp/xra1n-iproxy-normal.log"

SSH_OPTIONS=(
    -F /dev/null
    -i "$KEY"
    -o IdentitiesOnly=yes
    -o Tunnel=no
    -o ConnectTimeout=10
    -o ServerAliveInterval=5
    -o ServerAliveCountMax=6
    -o StrictHostKeyChecking=no
    -o UserKnownHostsFile=/dev/null
    -o LogLevel=ERROR
    -o HostKeyAlgorithms=+ecdsa-sha2-nistp521
    -o Ciphers=+aes128-ctr
    -p "$PORT"
)

if [[ -n ${XRA1N_REVERSE_PROXY:-} ]]; then
    SSH_OPTIONS+=(-R "$XRA1N_REVERSE_PROXY")
fi

if (( $# )); then
    ssh -T "${SSH_OPTIONS[@]}" root@localhost "$@"
else
    printf '[+] opening root SSH on localhost:%s\n' "$PORT"
    ssh "${SSH_OPTIONS[@]}" root@localhost
fi
