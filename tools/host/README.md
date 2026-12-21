# Host tools (macOS & Linux)

## macOS (Darwin arm64 / x86_64)

XRa1n runs natively on macOS using Apple's built-in `com.apple.usbmuxd` daemon
(`/var/run/usbmuxd`), IOKit USB enumeration (`ioreg -p IOUSB -l -w 0 -a`),
callout serial devices (`/dev/cu.usbmodem*` / `/dev/cu.usbserial*`), and a
native Mach-O bundle in `tools/host/darwin-<arch>/`.

### Prerequisites (Homebrew + Python)

```sh
brew install libimobiledevice libirecovery libusbmuxd libplist libtatsu libzip libusb sshpass zstd pkg-config
pip3 install pyusb
```

### Build and verify the native macOS bundle

```sh
./tools/setup-macos.sh
python3 host_tools.py --check
(cd "tools/host/darwin-$(uname -m)" && shasum -a 256 -c SHA256SUMS)
```

`tools/setup-macos.sh` builds and stages:

- `img4` — `xerub/img4lib` compiled with macOS `CommonCrypto` and Apple's
  `/usr/lib/libcompression.dylib` (`0x891` iBoot-compatible LZFSE).
- `idevicerestore` — pinned upstream commit
  [`60192e97`](https://github.com/libimobiledevice/idevicerestore/commit/60192e97f87d1bbab5c493684e0a245b0966363f)
  (`tools/idevicerestore.commit`) with macOS `deviceinterfaced.c` support
  linked against Homebrew's libimobiledevice stack.
- `usbliter8ctl` — PyUSB DFU control utility with explicit Homebrew
  `libusb-1.0.dylib` lookup.
- `apple-tss-ca-bundle.pem` — pinned Apple TSS Root CA bundle.
- `SHA256SUMS` — integrity manifest verified by `host_tools.py --check`.

Homebrew-provided tools (`irecovery`, `iproxy`, `idevice_id`, `idevicepair`,
`sshpass`, `zstd`) are resolved automatically from `PATH` / `/opt/homebrew/bin`
/ `/usr/local/bin` and verified non-ELF on macOS.

Apple's native `usbmuxd` daemon owns `/var/run/usbmuxd` under SIP; XRa1n never
kills or spawns a standalone `usbmuxd` process on macOS. If a Homebrew library
upgrade changes a dylib SONAME, re-run `./tools/setup-macos.sh` to rebuild
`idevicerestore` cleanly.

`XRA1N_TOOLS_DIR=/absolute/path/to/darwin-arm64` relocates the hash-checked
bundle.

## Linux/aarch64 (upstream)

The original Kali NetHunter Linux/aarch64 bundle remains under
`tools/host/linux-aarch64/` and is selected automatically when running on Linux.
