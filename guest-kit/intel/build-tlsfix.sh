#!/bin/bash
# Builds VirtualIntelMac's TLSFix (the guest Security.framework shims) from its pinned
# source with tlsfix-bind-host.patch: 2.3.3 accepted a certificate it had verified for one host
# on any other host, so its prebuilt shims cannot be shipped.
#
# VirtualIntelMac builds it with Xcode 10. This runs its own build-tlsfix.py unchanged with
# Xcode 16's clang and ld-classic, the last Apple linker that links i386, against the same
# period SDKs. Xcode 26/27 runners cannot run it: use macos-15 or macos-15-intel.
# Run:  ./build-tlsfix.sh outdir
set -euo pipefail

VIM_REPO=https://github.com/nfzerox/VirtualIntelMacOnAppleSilicon.git
VIM_COMMIT=63a0b6072a418621364560c374aef8b36da2fd4b   # VirtualIntelMac 2.3.3
HERE=$(cd "$(dirname "$0")" && pwd)
OUT=${1:?output directory}
[ -e "$OUT" ] && { echo "$OUT already exists" >&2; exit 1; }

CLANG=$(xcrun -f clang)
[ -x "$(dirname "$CLANG")/ld-classic" ] || { echo "This Xcode has no ld-classic: select Xcode 16" >&2; exit 1; }

WORK=$(mktemp -d -t tlsfix); trap 'rm -rf "$WORK"' EXIT
echo "==> Fetching VirtualIntelMac $VIM_COMMIT (TLSFix only)"
git clone -q --filter=blob:none --no-checkout "$VIM_REPO" "$WORK/vim"
git -C "$WORK/vim" checkout -q "$VIM_COMMIT" -- Source/TLSFix Source/scripts \
  Source/vendor/source/libressl Source/vendor/source/curl-8.12.1.tar.gz
git -C "$WORK/vim" apply "$HERE/tlsfix-bind-host.patch"

echo "==> Period SDKs"
SDKS="$WORK/vim/Source/resources/sdk"; mkdir -p "$SDKS"
while read -r v sha; do
  curl -sfL -o "$WORK/sdk.tar.xz" "https://github.com/phracker/MacOSX-SDKs/releases/download/11.3/MacOSX$v.sdk.tar.xz"
  got=$(shasum -a 256 "$WORK/sdk.tar.xz" | cut -d' ' -f1)
  [ "$got" = "$sha" ] || { echo "$v SDK checksum mismatch: $got" >&2; exit 1; }
  tar -xf "$WORK/sdk.tar.xz" -C "$SDKS"; rm "$WORK/sdk.tar.xz"
done <<'SDKLIST'
10.9 fcf88ce8ff0dd3248b97f4eb81c7909f2cc786725de277f4d05a2b935cc49de0
10.5 3970800422a5e22122b92e7ce2f30513714272e4cd9096e551b8bd27466e3c2b
10.4u d28276ce6b0f14af30f3bfdc171f8ef4033652da593578568f8be189506c1021
SDKLIST

# Where period_toolchain.py looks for its clang.
TC="$WORK/vim/Source/resources/xcode/XcodeMojave.app/Contents/Developer/Toolchains/XcodeDefault.xctoolchain/usr/bin"
mkdir -p "$TC"
printf '#!/bin/sh\nexec "%s" -Wno-unused-command-line-argument -Wl,-ld_classic "$@"\n' "$CLANG" > "$TC/clang"
chmod 755 "$TC/clang"

echo "==> Building TLSFix (build-tlsfix.py)"
python3 "$WORK/vim/Source/scripts/build-tlsfix.py" --output "$WORK/out" --jobs "$(sysctl -n hw.ncpu)" \
  > "$WORK/log" 2>&1 || { grep -n -i 'error\|undefined\|not found' "$WORK/log" | tail -40 >&2; tail -60 "$WORK/log" >&2; exit 1; }
grep -n 'TLSFix/tlsfix_macos.*warning' "$WORK/log" || true

# curl verifies by itself and never had the fault. Xcode 16 links programs with LC_MAIN, which
# 10.6 and 10.7 cannot start, so the curl pairs are VirtualIntelMac's own from its release.
ZIP_URL="https://github.com/nfzerox/VirtualIntelMacOnAppleSilicon/releases/download/2.3.3/VirtualIntelMac.2.3.3.zip"
ZIP_SHA=ab9897cbd9ca1ee634af5ebe8b5ecb344f22d5f2b6b718500b0c2b10dfe2ab96   # VirtualIntelMac 2.3.3 release
echo "==> Taking curl from the VirtualIntelMac 2.3.3 release"
curl -sfL -o "$WORK/release.zip" "$ZIP_URL"
echo "$ZIP_SHA  $WORK/release.zip" | shasum -a 256 -c - >/dev/null || { echo "VirtualIntelMac release checksum mismatch" >&2; exit 1; }
mkdir -p "$OUT"
for f in curl-libressl curl-libressl-10.4 curl-wrapper curl-wrapper-10.4; do
  unzip -q -j -o "$WORK/release.zip" "Virtual Intel Mac/Virtual Intel Mac.app/Contents/Resources/Runtime/TLSFix/$f" -d "$OUT"
done
# The guest's hardware video decoder (Install-Video.command) comes prebuilt from there too.
mkdir -p "$OUT/Video"
V="Virtual Intel Mac/Virtual Intel Mac.app/Contents/Resources/Runtime/PassthroughVideo"
unzip -q -j -o "$WORK/release.zip" "$V/VideoDecodeAcceleration" "$V/VideoToolbox" \
  "$V/VIMHardwareVideo.bundle/Contents/MacOS/VIMHardwareVideo" -d "$OUT/Video"
unzip -p "$WORK/release.zip" "$V/VIMHardwareVideo.bundle/Contents/Info.plist" > "$OUT/Video/VIMHardwareVideo.plist"
# So does the guest's OpenCL (Install-OpenCL.command): the 32-bit half needs Mojave's Xcode to build.
mkdir -p "$OUT/OpenCL"
V="Virtual Intel Mac/Virtual Intel Mac.app/Contents/Resources/Runtime/PassthroughOpenCL"
unzip -q -j -o "$WORK/release.zip" "$V/OpenCL" "$V/OpenCL-10.6" -d "$OUT/OpenCL"
for f in Security Security-10.5 Security-10.4 cacert.pem; do cp "$WORK/out/$f" "$OUT/"; done
(cd "$OUT" && find . -type f -exec shasum -a 256 {} +)
