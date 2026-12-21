#!/usr/bin/env bash
# Build and stage the native macOS host-tool bundle for XRa1n.
#
# Builds:
#   - img4 (xerub/img4lib with macOS CommonCrypto + libcompression 0x891 LZFSE)
#   - idevicerestore (pinned commit from tools/idevicerestore.commit with Darwin
#     deviceinterfaced support against Homebrew libimobiledevice stack)
# Stages:
#   - usbliter8ctl (macOS libusb-aware PyUSB control script)
#   - apple-tss-ca-bundle.pem (pinned Apple Root CA bundle)
#   - SHA256SUMS (verified by host_tools.py --check)

set -euo pipefail

ROOT=$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)
ARCH=$(uname -m)
if [[ "$(uname -s)" != "Darwin" ]]; then
    printf '[!] tools/setup-macos.sh must be run on macOS\n' >&2
    exit 1
fi

BUNDLE_DIR="$ROOT/tools/host/darwin-$ARCH"
CACHE_DIR="$ROOT/.setup-cache"
IDEVICERESTORE_COMMIT=$(tr -d '[:space:]' < "$ROOT/tools/idevicerestore.commit")
CA_SOURCE="$ROOT/tools/host/linux-aarch64/apple-tss-ca-bundle.pem"
EXPECTED_CA_SHA="0fbf5cc4030cc5157dc1d7bf6e38660664794898bff8fd9ea6b2ae441a8ce22c"
JOBS=$(sysctl -n hw.logicalcpu 2>/dev/null || printf '4')

say() { printf '[*] %s\n' "$1"; }
die() { printf '[!] %s\n' "$1" >&2; exit 1; }

require_cmd() {
    command -v "$1" >/dev/null 2>&1 || die "missing required command: $1"
}

atomic_install() {
    local src="$1" dst="$2" mode="${3:-0755}"
    local tmp="$dst.setup-new.$$"
    cp "$src" "$tmp"
    chmod "$mode" "$tmp"
    mv -f "$tmp" "$dst"
}

# Ensure Homebrew bin is visible when invoked from minimal shells.
for brew_bin in /opt/homebrew/bin /usr/local/bin; do
    if [[ -d "$brew_bin" && ":$PATH:" != *":$brew_bin:"* ]]; then
        PATH="$brew_bin:$PATH"
    fi
done
export PATH

require_cmd git
require_cmd clang
require_cmd make
require_cmd pkg-config
require_cmd python3
require_cmd shasum

PKG_CONFIG_PATH_EXT="${PKG_CONFIG_PATH:-}"
if command -v brew >/dev/null 2>&1; then
    BREW_PREFIX=$(brew --prefix)
    PKG_CONFIG_PATH_EXT="$BREW_PREFIX/lib/pkgconfig:$BREW_PREFIX/opt/libtatsu/lib/pkgconfig:$BREW_PREFIX/opt/openssl@3/lib/pkgconfig:$PKG_CONFIG_PATH_EXT"
fi
export PKG_CONFIG_PATH="$PKG_CONFIG_PATH_EXT"

MISSING_PKGS=()
for pkg in libirecovery-1.0 libimobiledevice-1.0 libusbmuxd-2.0 libplist-2.0 \
           libimobiledevice-glue-1.0 libtatsu-1.0 libzip libcurl zlib libusb-1.0; do
    pkg-config --exists "$pkg" || MISSING_PKGS+=("$pkg")
done
if (( ${#MISSING_PKGS[@]} )); then
    die "missing pkg-config libraries (${MISSING_PKGS[*]}). Install via Homebrew:
    brew install libimobiledevice libirecovery libusbmuxd libplist libtatsu libzip libusb sshpass zstd pkg-config"
fi

mkdir -p "$BUNDLE_DIR" "$CACHE_DIR"

# 1. Stage Apple TSS CA bundle.
[[ -f "$CA_SOURCE" ]] || die "missing CA source: $CA_SOURCE"
CA_ACTUAL=$(shasum -a 256 "$CA_SOURCE" | awk '{print $1}')
[[ "$CA_ACTUAL" == "$EXPECTED_CA_SHA" ]] || die "Apple TSS CA bundle SHA-256 mismatch"
atomic_install "$CA_SOURCE" "$BUNDLE_DIR/apple-tss-ca-bundle.pem" 0644

# 2. Ensure usbliter8ctl is present and executable in the target arch bundle.
if [[ ! -f "$BUNDLE_DIR/usbliter8ctl" ]]; then
    if [[ -f "$ROOT/tools/host/darwin-arm64/usbliter8ctl" ]]; then
        atomic_install "$ROOT/tools/host/darwin-arm64/usbliter8ctl" "$BUNDLE_DIR/usbliter8ctl" 0755
    else
        atomic_install "$ROOT/tools/host/linux-aarch64/usbliter8ctl" "$BUNDLE_DIR/usbliter8ctl" 0755
    fi
else
    chmod 0755 "$BUNDLE_DIR/usbliter8ctl"
fi

# 3. Build xerub/img4lib with native macOS CommonCrypto + Apple libcompression (0x891 LZFSE).
IMG4_SRC="$CACHE_DIR/img4lib"
if [[ ! -d "$IMG4_SRC/.git" ]]; then
    say "cloning xerub/img4lib"
    git clone --depth 1 https://github.com/xerub/img4lib.git "$IMG4_SRC"
fi
say "building native macOS img4 (CommonCrypto + libcompression 0x891)"
make -C "$IMG4_SRC" clean >/dev/null 2>&1 || true
# Modern macOS keeps libcompression in the dyld shared cache (no on-disk
# /usr/lib/libcompression.dylib for img4lib's $(wildcard ...)), so enable
# USE_LIBCOMPRESSION and CommonCrypto frameworks explicitly.
make -C "$IMG4_SRC" -j"$JOBS" \
    CC=clang LD=clang COMMONCRYPTO=1 \
    CFLAGS='-Wall -W -pedantic -Wno-variadic-macros -Wno-multichar -Wno-four-char-constants -Wno-unused-parameter -O2 -I. -g -DiOS10 -DDER_MULTIBYTE_TAGS=1 -DDER_TAG_SIZE=8 -D__unused="__attribute__((unused))" -DUSE_LIBCOMPRESSION -DUSE_COMMONCRYPTO' \
    LDLIBS='-lcompression -framework Security -framework CoreFoundation'
[[ -x "$IMG4_SRC/img4" ]] || die "img4 build did not produce binary"
atomic_install "$IMG4_SRC/img4" "$BUNDLE_DIR/img4" 0755
codesign --force --sign - "$BUNDLE_DIR/img4" >/dev/null 2>&1 || true

# 4. Build libimobiledevice/idevicerestore at exact pinned commit.
IDEVICE_SRC="$CACHE_DIR/idevicerestore-$IDEVICERESTORE_COMMIT"
if [[ ! -f "$IDEVICE_SRC/src/idevicerestore.c" ]]; then
    say "fetching libimobiledevice/idevicerestore @ $IDEVICERESTORE_COMMIT"
    rm -rf "$IDEVICE_SRC"
    git clone --no-checkout https://github.com/libimobiledevice/idevicerestore.git "$IDEVICE_SRC"
    git -C "$IDEVICE_SRC" fetch --depth 1 origin "$IDEVICERESTORE_COMMIT"
    git -C "$IDEVICE_SRC" checkout --detach "$IDEVICERESTORE_COMMIT"
fi

IDEVICE_BUILD="$CACHE_DIR/idevicerestore-build-$ARCH-$IDEVICERESTORE_COMMIT"
rm -rf "$IDEVICE_BUILD"
mkdir -p "$IDEVICE_BUILD"

if command -v autoconf >/dev/null 2>&1 && command -v automake >/dev/null 2>&1 && (command -v glibtoolize >/dev/null 2>&1 || command -v libtoolize >/dev/null 2>&1); then
    say "building idevicerestore via autotools"
    (cd "$IDEVICE_SRC" && NOCONFIGURE=1 ./autogen.sh)
    (cd "$IDEVICE_BUILD" && "$IDEVICE_SRC/configure")
    make -C "$IDEVICE_BUILD" -j"$JOBS"
    IDEVICE_BIN="$IDEVICE_BUILD/src/idevicerestore"
else
    say "building idevicerestore directly with clang + pkg-config (no autotools required)"
    VERSION=$(git -C "$IDEVICE_SRC" describe --always --tags 2>/dev/null || printf '%s' "${IDEVICERESTORE_COMMIT:0:12}")
    cat > "$IDEVICE_BUILD/config.h" <<EOF
#define PACKAGE "idevicerestore"
#define PACKAGE_NAME "idevicerestore"
#define PACKAGE_TARNAME "idevicerestore"
#define PACKAGE_VERSION "$VERSION"
#define PACKAGE_STRING "idevicerestore $VERSION"
#define PACKAGE_BUGREPORT "https://github.com/libimobiledevice/idevicerestore/issues"
#define PACKAGE_URL "https://libimobiledevice.org"
#define VERSION "$VERSION"
#define _DARWIN_BETTER_REALPATH 1
#define HAVE_STRSEP 1
#define HAVE_STRCSPN 1
#define HAVE_MKSTEMP 1
#define HAVE_REALPATH 1
#define HAVE_LOCALTIME_R 1
#define HAVE_IDEVICE_E_TIMEOUT 1
#define HAVE_RESTORE_E_RECEIVE_TIMEOUT 1
#define HAVE_ENUM_IDEVICE_CONNECTION_TYPE 1
#define HAVE_REVERSE_PROXY 1
#define HAVE_LIMERA1N 1
#define __LITTLE_ENDIAN 1234
#define __BIG_ENDIAN 4321
#define __BYTE_ORDER 1234
EOF
    PKGS=(libirecovery-1.0 libimobiledevice-1.0 libusbmuxd-2.0 libplist-2.0 \
          libimobiledevice-glue-1.0 libtatsu-1.0 libzip libcurl zlib)
    # shellcheck disable=SC2207
    CFLAGS_ARR=($(pkg-config --cflags "${PKGS[@]}"))
    # shellcheck disable=SC2207
    LIBS_ARR=($(pkg-config --libs "${PKGS[@]}"))
    SRCS=(
        idevicerestore.c log.c common.c fls.c mbn.c img3.c img4.c ftab.c
        ipsw.c normal.c dfu.c recovery.c restore.c asr.c fdr.c ace3.c
        download.c locking.c deviceinterfaced.c limera1n.c
    )
    OBJS=()
    for src in "${SRCS[@]}"; do
        obj="$IDEVICE_BUILD/${src%.c}.o"
        clang -O2 -Wno-multichar -DHAVE_CONFIG_H \
            -I"$IDEVICE_BUILD" -I"$IDEVICE_SRC/src" \
            "${CFLAGS_ARR[@]}" \
            -c "$IDEVICE_SRC/src/$src" -o "$obj"
        OBJS+=("$obj")
    done
    IDEVICE_BIN="$IDEVICE_BUILD/idevicerestore"
    clang -O2 "${OBJS[@]}" "${LIBS_ARR[@]}" -lm -lpthread -o "$IDEVICE_BIN"
fi

[[ -x "$IDEVICE_BIN" ]] || die "idevicerestore build did not produce executable"
atomic_install "$IDEVICE_BIN" "$BUNDLE_DIR/idevicerestore" 0755
codesign --force --sign - "$BUNDLE_DIR/idevicerestore" >/dev/null 2>&1 || true

# 5. Write deterministic SHA256SUMS for bundled files.
say "generating $BUNDLE_DIR/SHA256SUMS"
(
    cd "$BUNDLE_DIR"
    shasum -a 256 apple-tss-ca-bundle.pem idevicerestore img4 usbliter8ctl > SHA256SUMS.new
    mv -f SHA256SUMS.new SHA256SUMS
)

say "verifying macOS host bundle"
python3 "$ROOT/host_tools.py" --check
"$BUNDLE_DIR/idevicerestore" --version
say "macOS host bundle ready: $BUNDLE_DIR"
