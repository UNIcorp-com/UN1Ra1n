#!/usr/bin/env bash
# Manage normal-boot runtime tweaks (lhookctl), respring, and TrollStore Lite on XRa1n XR.
set -euo pipefail

ROOT=$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)
SSH="$ROOT/tools/ssh-normal.sh"
FINALIZE="$ROOT/tools/xra1n-finalize.py"

usage() {
    cat <<'EOF'
Usage: xra1n-tweaks.sh [--status | --enable | --disable | --respring | --install-trollstore]

  --status              Check lhookctl state, TrollStore Lite, and Sileo registration
  --enable              Enable lhookctl for this boot and reload system daemons + SpringBoard
  --disable             Disable lhookctl for this boot and reload SpringBoard
  --respring            Reload SpringBoard (sbreload / killall SpringBoard)
  --install-trollstore  Install com.opa334.trollstorelite via Havoc APT and restore patched Sileo
EOF
}

if [[ $# -ne 1 ]]; then
    usage >&2
    exit 2
fi

REMOTE_PATH='export PATH=/var/jb/usr/bin:/var/jb/bin:/var/jb/usr/sbin:/var/jb/sbin:/usr/bin:/bin:/usr/sbin:/sbin'

case "$1" in
    --status)
        "$SSH" "$REMOTE_PATH
echo '[*] lhookctl status:'
/var/jb/usr/bin/lhookctl status 2>&1 || true
echo '[*] TrollStore Lite:'
dpkg-query -W -f='\${Package} \${Version} (\${Status})\n' com.opa334.trollstorelite 2>/dev/null || echo 'not installed'
echo '[*] Apps in /var/jb/Applications:'
ls -1 /var/jb/Applications 2>/dev/null || true
"
        ;;
    --enable)
        "$SSH" "$REMOTE_PATH
set -eu
echo '[*] enabling lhook for this boot...'
/var/jb/usr/bin/lhookctl enable
echo '[*] reloading userland daemons (installd, App Store, nehelper, coreauthd, Preferences, SpringBoard)...'
for proc in installd installcoordinationd appstored amsengagementd itunesstored amsaccountsd akd AppStore nehelper nesessionmanager fileproviderd coreauthd Preferences; do
    killall -9 \"\$proc\" 2>/dev/null || true
done
if command -v sbreload >/dev/null 2>&1; then
    sbreload || killall -9 SpringBoard 2>/dev/null || true
else
    killall -9 SpringBoard 2>/dev/null || true
fi
echo '[+] lhook enabled and daemons reloaded'
"
        ;;
    --disable)
        "$SSH" "$REMOTE_PATH
set -eu
echo '[*] disabling lhook for this boot...'
/var/jb/usr/bin/lhookctl disable
if command -v sbreload >/dev/null 2>&1; then
    sbreload || killall -9 SpringBoard 2>/dev/null || true
else
    killall -9 SpringBoard 2>/dev/null || true
fi
echo '[+] lhook disabled and SpringBoard reloaded'
"
        ;;
    --respring)
        "$SSH" "$REMOTE_PATH
if command -v sbreload >/dev/null 2>&1; then
    sbreload || killall -9 SpringBoard 2>/dev/null || true
else
    killall -9 SpringBoard 2>/dev/null || true
fi
echo '[+] SpringBoard reloaded'
"
        ;;
    --install-trollstore)
        "$SSH" "$REMOTE_PATH
set -eu
export DEBIAN_FRONTEND=noninteractive
mkdir -p /var/jb/etc/apt/sources.list.d
cat <<'SRC' > /var/jb/etc/apt/sources.list.d/havoc.sources
Types: deb
URIs: https://havoc.app/
Suites: ./
Components:
SRC
chown mobile:staff /var/jb/etc/apt/sources.list.d/havoc.sources
chmod 0644 /var/jb/etc/apt/sources.list.d/havoc.sources
echo '[*] refreshing APT package lists (requires internet/VPN on iPhone)...'
apt-get update -o Acquire::http::Timeout=15 -o Acquire::https::Timeout=15
echo '[*] installing com.opa334.trollstorelite...'
apt-get -y -o Acquire::https::Timeout=20 install com.opa334.trollstorelite
echo '[*] verifying trollstorehelper check-ldid...'
/var/jb/Applications/TrollStoreLite.app/trollstorehelper check-ldid
echo '[+] TrollStore Lite installed'
"
        echo "[*] restoring patched system Sileo registration..."
        python3 "$FINALIZE" --apply
        ;;
    -h|--help)
        usage
        ;;
    *)
        usage >&2
        exit 2
        ;;
esac
