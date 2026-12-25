#!/bin/bash
# Intel Mac guest kit for UTM's "OpenGL Passthrough" (VMware SVGA II) option: ONE kit for
# Mac OS X 10.5 Leopard and 10.6 Snow Leopard ... 10.13 High Sierra.
#
# Builds:
#   EFI.img          - one OpenCore boot disk for Snow Leopard ... High Sierra (build-intel-efi.py:
#                      each guest's VMsvga2/VMsvga2Accel and period audio, loaded only on its
#                      own Darwin version).
#   EFI-Leopard.img  - Leopard's own disk (32-bit kernel scheme, MacBookPro5,3), from
#                      VirtualIntelMac's build-opengl-firmware.py.
#   GuestTools.iso   - every guest's OpenGL payload under Payload/<guest>/ and an
#                      Install.command that installs the one for the running OS.
#   CODE.fd / VARS.fd - VirtualIntelMac's OVMF pair (optional; UTM's own UEFI boots EFI.img).
#
# Everything comes from VirtualIntelMacOnAppleSilicon (MIT) at a pinned commit; VMsvga2.kext
# is recompiled with UTM's mode list for Snow Leopard ... High Sierra (see below).
# Run on the Mac host:  TLSFIX_DIR=dir ./build-kit.sh [outdir]   (dir: build-tlsfix.sh output)
set -euo pipefail

VIM_REPO=https://github.com/nfzerox/VirtualIntelMacOnAppleSilicon.git
VIM_COMMIT=63a0b6072a418621364560c374aef8b36da2fd4b   # VirtualIntelMac 2.3.3

# guest:version:SDK. SDK is the phracker period SDK (sha256-pinned) the Retina VMsvga2 is built
# with. Where the guest's own SDK there lacks the guest's real kernel ABI, a later one is used
# with the guest as deployment target (Lion, Yosemite) or one header is corrected (Sierra); the
# result's kernel imports match VirtualIntelMac's own prebuilt driver for that guest.
GUESTS="snowleopard:10.6:10.6 lion:10.7:10.8 mountainlion:10.8:10.8 mavericks:10.9:10.9
yosemite:10.10:10.11 elcapitan:10.11:10.11 sierra:10.12:10.12 highsierra:10.13:10.13"
sdk_sha() {
  case "$1" in
    10.6)  echo ad93f3e25c1ee71e457ced1a9c106c2e6741afb96252f259a5b7c625d1156fe8 ;;
    10.8) echo 7008e89e154244b9bb7099c92fc5a04d0ab33897e42f36fc00d563b25a187d9f ;;
    10.9) echo fcf88ce8ff0dd3248b97f4eb81c7909f2cc786725de277f4d05a2b935cc49de0 ;;
    10.11) echo d080fc672d94f95eb54651c37ede80f61761ce4c91f87061e11a20222c8d00c8 ;;
    10.12) echo b314704d85934481c9927a0450db1768baf9af9efe649562fcb1a503bb44512f ;;
    10.13) echo 1d2984acab2900c73d076fbd40750035359ee1abe1a6c61eafcd218f68923a5a ;;
  esac
}
HERE=$(cd "$(dirname "$0")" && pwd)
OUT=${1:-"$PWD/IntelGuestKit"}
[ -e "$OUT" ] && { echo "$OUT already exists" >&2; exit 1; }
TLSFIX_FILES="Security Security-10.5 Security-10.4 cacert.pem curl-libressl curl-libressl-10.4 curl-wrapper curl-wrapper-10.4"
for f in $TLSFIX_FILES; do
  [ -f "${TLSFIX_DIR:-}/$f" ] && [ -d "${TLSFIX_DIR:-}/Video" ] && [ -d "${TLSFIX_DIR:-}/OpenCL" ] || { echo "Set TLSFIX_DIR to build-tlsfix.sh's output (needs Xcode 16)" >&2; exit 1; }
done

# build-opengl-firmware.py needs Python >= 3.11 (hashlib.file_digest).
PY=""
for c in python3.14 python3.13 python3.12 python3.11 python3; do
  p=$(command -v "$c" || true)
  [ -n "$p" ] && "$p" -c 'import sys; sys.exit(sys.version_info < (3, 11))' && { PY=$p; break; }
done
[ -n "$PY" ] || { echo "Python 3.11 or newer is required (brew install python)" >&2; exit 1; }

WORK=$(mktemp -d -t intel-guest-kit)
trap 'rm -rf "$WORK"' EXIT
NAMES=""
for e in $GUESTS; do NAMES="$NAMES ${e%%:*}"; done

echo "==> Fetching VirtualIntelMac $VIM_COMMIT (only the files the kit needs)"
git clone -q --filter=blob:none --no-checkout "$VIM_REPO" "$WORK/vim"
P=Source/prebuilt/PassthroughOpenGL
DIRS=""
for g in $NAMES leopard; do DIRS="$DIRS $P/$g"; done
# shellcheck disable=SC2086
git -C "$WORK/vim" checkout -q "$VIM_COMMIT" -- \
  Source/scripts Source/compat/PassthroughOpenGLBootPolicy.h \
  Source/vendor/app-firmware-inputs.tar.gz Source/vendor/patches \
  Source/vendor/opengl-opencore-source.tar.xz Source/vendor/opengl-opencore-source.sha256 \
  Source/vendor/opengl-opencore-metadata-source.tar.xz Source/vendor/opengl-opencore-metadata-source.sha256 \
  Source/prebuilt/firmware/OVMF_CODE.fd Source/vendor/source/VMsvga2 \
  "$P/common" "$P/Firmware" $DIRS LICENSE

# UTM change (vmsvga2-hidpi-modes.patch): VMsvga2 offers sizes with the shape of the host's
# panel (window or full screen; Retina sizes on a HiDPI panel) and publishes its full mode list
# after a host-requested switch, so System Preferences -> Displays switches the resolution.
# VMsvga2.kext is rebuilt per guest with VirtualIntelMac's own build-opengl-kernel.py;
# VMsvga2Accel stays VirtualIntelMac's prebuilt (class layout unchanged).
echo "==> Building VMsvga2.kext with the panel mode list for each guest (needs Xcode or its Command Line Tools)"
git -C "$WORK/vim" apply "$HERE/vmsvga2-hidpi-modes.patch"
for e in $GUESTS; do
  g=${e%%:*}; r=${e#*:}; VERSION=${r%%:*}; SDK=${r#*:}
  if [ ! -d "$WORK/MacOSX$SDK.sdk" ]; then
    curl -sfL -o "$WORK/sdk.tar.xz" "https://github.com/phracker/MacOSX-SDKs/releases/download/11.3/MacOSX$SDK.sdk.tar.xz"
    echo "$(sdk_sha "$SDK")  $WORK/sdk.tar.xz" | shasum -a 256 -c - >/dev/null \
      || { echo "$SDK SDK checksum mismatch" >&2; exit 1; }
    tar -xf "$WORK/sdk.tar.xz" -C "$WORK"; rm "$WORK/sdk.tar.xz"
    if [ "$SDK" = 10.6 ]; then
      # The 10.6 SDK's kext libraries predate 8-byte member alignment, which today's ld requires
      # for 64-bit members ("64-bit mach-o not 8-byte aligned"). Repack their x86_64 members
      # unchanged with today's libtool.
      for lib in libkmod.a libkmodc++.a; do
        L="$WORK/MacOSX10.6.sdk/usr/lib/$lib"; X="$WORK/repack-$lib"
        mkdir -p "$X"
        if lipo -info "$L" | grep -q "^Architectures in the fat file"; then
          lipo "$L" -thin x86_64 -output "$X/thin.a"
        else
          cp "$L" "$X/thin.a"
        fi
        (cd "$X" && ar -x thin.a && rm thin.a)
        libtool -static -o "$L" "$X"/*.o
      done
    fi
    if [ "$SDK" = 10.12 ]; then
      # Sierra 10.12.4+ uses IOFramebuffer's reserved slot 1 for setGammaTable(..., syncToVBL);
      # the 10.12.0 SDK header still marks it unused. Declare it as the shipping kernel has it.
      "$PY" -I - "$WORK/MacOSX10.12.sdk/System/Library/Frameworks/Kernel.framework/Headers/IOKit/graphics/IOFramebuffer.h" <<'PYIN'
import sys
f = sys.argv[1]; t = open(f).read()
old = '    OSMetaClassDeclareReservedUnused(IOFramebuffer, 1);\n'
assert t.count(old) == 1
open(f, 'w').write(t.replace(old, 'public:\n    virtual IOReturn setGammaTable( UInt32 channelCount, UInt32 dataCount,\n'
    '                                   UInt32 dataWidth, void * data, bool syncToVBL );\n'
    '    OSMetaClassDeclareReservedUsed(IOFramebuffer, 1);\nprivate:\n'))
PYIN
    fi
  fi
  # VMsvga2Accel needs probe headers outside the kit's checkout; only VMsvga2 is used, so its failure is expected.
  "$PY" -I "$WORK/vim/Source/scripts/build-opengl-kernel.py" --sdk "$WORK/MacOSX$SDK.sdk" --guest-version "$VERSION" \
    --cc "$(xcrun -f clang)" --output "$WORK/kernel-$g" >"$WORK/kernel-$g.log" 2>&1 || true
  K="$WORK/kernel-$g/VMsvga2.kext/Contents/MacOS/VMsvga2"
  [ -f "$K" ] && lipo "$K" -verify_arch x86_64 || { cat "$WORK/kernel-$g.log" >&2; echo "VMsvga2 build failed ($g)" >&2; exit 1; }
  cp "$K" "$WORK/vim/$P/$g/Kernel/VMsvga2.kext/Contents/MacOS/VMsvga2"
  echo "    $g: VMsvga2 built with the $SDK SDK"
done

# UTM change (vim-guest-padded-self-view.patch): Quartz GL samples a window's own backing
# (the masked self-copy behind a pulsing default button) with the backing's padded size,
# which VirtualIntelMac's live drawable view rejected, so it sampled a stale CPU image
# (frozen pulse, bold "OK"). Rebuild Snow Leopard's x86_64 slices of GLEngine and
# libVIMPassthroughOpenGL from source with the fix; i386 stays VirtualIntelMac's prebuilt.
# The 10.9 SDK stubs record ApplicationServices 64.0.0; fix-dylib-compat.py lowers it to
# 10.6's 1.0.0, or dyld refuses the engine ("invalid code module").
# (VirtualIntelMac 2.3.x takes the GL_RED/GL_RG IOSurface planes VLC 3 binds natively, so the
# earlier RG plane patch and Mavericks' rebuild are gone: its prebuilt pair is used as shipped.)
echo "==> Rebuilding Snow Leopard's x86_64 PassthroughOpenGL guest pair with the Quartz GL self-view fix"
git -C "$WORK/vim" checkout -q "$VIM_COMMIT" -- Source/PassthroughOpenGL Source/compat Source/probes
git -C "$WORK/vim" apply "$HERE/vim-guest-padded-self-view.patch"
mkdir -p "$WORK/gl-sdk"
for v in 10.9 10.6; do
  [ -d "$WORK/MacOSX$v.sdk" ] && cp -R "$WORK/MacOSX$v.sdk" "$WORK/gl-sdk/" && continue
  curl -sfL -o "$WORK/gl-sdk.tar.xz" "https://github.com/phracker/MacOSX-SDKs/releases/download/11.3/MacOSX$v.sdk.tar.xz"
  echo "$(sdk_sha "$v")  $WORK/gl-sdk.tar.xz" | shasum -a 256 -c - >/dev/null || { echo "$v SDK checksum mismatch" >&2; exit 1; }
  tar -xf "$WORK/gl-sdk.tar.xz" -C "$WORK/gl-sdk"; rm "$WORK/gl-sdk.tar.xz"
done
B="$WORK/vim/Source/scripts/build-opengl-guest-gl-pair"
n=$(grep -n '^install_name_tool -change' "$B" | cut -d: -f1)
head -n "$n" "$B" | sed -e 's/ -arch i386//' -e 's/ -Werror / -Wno-error /' > "$WORK/vim/Source/scripts/build-gl-pair-x64"
chmod +x "$WORK/vim/Source/scripts/build-gl-pair-x64"
VIM_OPENGL_CC="$(xcrun -f clang)" VIM_OPENGL_SDK="$WORK/gl-sdk/MacOSX10.9.sdk" VIM_OPENGL_WIRE_SDK="$WORK/gl-sdk/MacOSX10.9.sdk" \
VIM_OPENGL_DISPATCH_SDK="$WORK/gl-sdk/MacOSX10.6.sdk" VIM_OPENGL_MIN_VERSION=10.6 VIM_GUEST_GL_PAIR_BUILD="$WORK/gl-pair" \
  "$WORK/vim/Source/scripts/build-gl-pair-x64" >"$WORK/gl-pair.log" 2>&1 || { tail -40 "$WORK/gl-pair.log" >&2; echo "guest GL build failed" >&2; exit 1; }
for b in GLEngine libVIMPassthroughOpenGL.dylib; do
  G="$WORK/vim/$P/snowleopard/GuestTools/$b"
  lipo "$G" -replace x86_64 "$WORK/gl-pair/$b" -output "$WORK/$b.fixed"
  "$PY" -I "$HERE/fix-dylib-compat.py" "$WORK/$b.fixed"
  codesign --force --sign - --digest-algorithm=sha1,sha256 "$WORK/$b.fixed"
  mv "$WORK/$b.fixed" "$G"
done

echo "==> Building the OpenCore disk for$NAMES (build-intel-efi.py)"
# shellcheck disable=SC2086
"$PY" -I "$HERE/build-intel-efi.py" --vim "$WORK/vim" --output "$WORK/firmware" $NAMES >/dev/null

echo "==> Building Leopard's OpenCore disk (VirtualIntelMac build-opengl-firmware.py)"
PYTHONPATH="$WORK/vim/Source/scripts" "$PY" "$WORK/vim/Source/scripts/build-opengl-firmware.py" \
  --guest leopard --output "$WORK/firmware-leopard" >/dev/null

echo "==> Building GuestTools.iso"
ISO="$WORK/iso"
for g in $NAMES leopard; do
  T="$WORK/vim/$P/$g/GuestTools"; D="$ISO/Payload/$g"
  [ -f "$T/GLEngine" ] && [ -f "$T/libVIMPassthroughOpenGL.dylib" ] || { echo "$g: no GL engine pair in VirtualIntelMac" >&2; exit 1; }
  mkdir -p "$D"
  cp "$T/GLEngine" "$T/libVIMPassthroughOpenGL.dylib" "$D/"
  chmod 755 "$D/GLEngine" "$D/libVIMPassthroughOpenGL.dylib"
  if [ -d "$T/VMsvga2GA.plugin" ]; then
    cp -R "$T/VMsvga2GA.plugin" "$D/"
    chmod 755 "$D/VMsvga2GA.plugin/Contents/MacOS/VMsvga2GA"
  fi
  # VirtualIntelMac's display-density agent: selects the 2x mode after a host (window) resize.
  if [ -f "$T/opengl-display-agent" ]; then
    cp "$T/opengl-display-agent" "$T/com.virtualintelmac.opengl-display.plist" "$D/"
    chmod 755 "$D/opengl-display-agent"
  fi
  # VirtualIntelMac's guest helpers for UTM's text clipboard sharing: the root agent (QGA
  # protocol on COM2) and the clipboard helper (COM1, started in the user's session).
  if [ -f "$T/opengl-guest-agent" ] && [ -f "$T/guest-clipboard" ]; then
    cp "$T/opengl-guest-agent" "$T/guest-clipboard" "$HERE/com.utmapp.intel-guest-agent.plist" "$D/"
    chmod 755 "$D/opengl-guest-agent" "$D/guest-clipboard"
  fi
  echo "    $g: $(ls "$D" | tr '\n' ' ')"
done
# TLSFix (modern HTTPS/TLS 1.3 for Tiger ... High Sierra), built by build-tlsfix.sh from
# VirtualIntelMac's source with the host check its 2.3.3 release lacks (tlsfix-bind-host.patch).
# Install-TLSFix.command does on the running guest what VirtualIntelMac's host installer does offline.
echo "==> Adding TLSFix from $TLSFIX_DIR"
mkdir -p "$ISO/TLSFix"
for f in $TLSFIX_FILES; do cp "$TLSFIX_DIR/$f" "$ISO/TLSFix/"; done
# Apple's codesign_allocate (APSL), which VirtualIntelMac ships for guests without Xcode's tools.
git -C "$WORK/vim" checkout -q "$VIM_COMMIT" -- Source/vendor/guest-codesign
cp "$WORK/vim/Source/vendor/guest-codesign/codesign_allocate" "$ISO/TLSFix/"
cp "$WORK/vim/Source/vendor/guest-codesign/APPLE_LICENSE" "$ISO/LICENSE-codesign_allocate.txt"
chmod 755 "$ISO/TLSFix/"* ; chmod 644 "$ISO/TLSFix/cacert.pem"
cp -R "$TLSFIX_DIR/Video" "$ISO/Video"
chmod 755 "$ISO/Video" "$ISO/Video/"* ; chmod 644 "$ISO/Video/VIMHardwareVideo.plist"
cp "$HERE/install-video.command" "$ISO/Install-Video.command"; chmod 755 "$ISO/Install-Video.command"
cp -R "$TLSFIX_DIR/OpenCL" "$ISO/OpenCL"
cp "$ISO/TLSFix/codesign_allocate" "$ISO/OpenCL/"; chmod 755 "$ISO/OpenCL" "$ISO/OpenCL/"*
cp "$HERE/install-opencl.command" "$ISO/Install-OpenCL.command"; chmod 755 "$ISO/Install-OpenCL.command"
cp "$HERE/install-tlsfix.command" "$ISO/Install-TLSFix.command"
cp "$HERE/tlsfix-fat.py" "$ISO/tlsfix-fat.py"
chmod 755 "$ISO/Install-TLSFix.command"
cp "$HERE/install.command" "$ISO/Install.command"
# The display drivers of the OpenCore disks just built, for update-efi-drivers.sh: a VM made
# with an earlier kit gets them into its own OpenCore disk when the kit is installed.
echo "==> Display drivers for the installer"
"$PY" -I "$HERE/efi-kexts.py" --vim "$WORK/vim" "$WORK/firmware/EFI.img" "$ISO/Firmware/Generic"
"$PY" -I "$HERE/efi-kexts.py" --vim "$WORK/vim" "$WORK/firmware-leopard/EFI.img" "$ISO/Firmware/Leopard"
cp "$HERE/update-efi-drivers.sh" "$ISO/update-efi-drivers.sh"
# Current IANA time zone database. "fat" TZif files: the readers of Mac OS X 10.5-10.13 use
# only the version 1 data that slim files leave out.
echo "==> Time zones"
# The newest release ICU publishes its time zone data for; the IANA files use the same one.
TZV=$(curl -fsSL https://api.github.com/repos/unicode-org/icu-data/contents/tzdata/icunew |
  "$PY" -c 'import json, sys; print(max(e["name"] for e in json.load(sys.stdin) if e["type"] == "dir"))')
curl -fsSL "https://data.iana.org/time-zones/releases/tzdata$TZV.tar.gz" -o "$WORK/tzdata.tar.gz"
mkdir -p "$WORK/tzdata" && tar -xzf "$WORK/tzdata.tar.gz" -C "$WORK/tzdata"
(cd "$WORK/tzdata" && zic -b fat -d "$ISO/ZoneInfo" africa antarctica asia australasia europe \
  northamerica southamerica etcetera backward)
cp "$WORK/tzdata/zone.tab" "$WORK/tzdata/iso3166.tab" "$ISO/ZoneInfo/"
cp "$WORK/tzdata/version" "$ISO/ZoneInfo/+VERSION"
cp "$HERE/update-zoneinfo.sh" "$ISO/update-zoneinfo.sh"
# Foundation takes offsets from ICU's data, not from the TZif files: the same release for
# ICU 4.4 and later as published, and for 10.6's ICU 4.0 in the ICU 3.8-4.2 layout.
ICUD="https://raw.githubusercontent.com/unicode-org/icu-data/main/tzdata/icunew/$TZV/44"
mkdir -p "$ISO/ICU/44" "$ISO/ICU/40"
for f in zoneinfo64 metaZones timezoneTypes windowsZones; do
  curl -fsSL "$ICUD/le/$f.res" -o "$ISO/ICU/44/$f.res"
done
curl -fsSL "$ICUD/zoneinfo64.txt" -o "$WORK/zoneinfo64.txt"
"$PY" -I "$HERE/icu-zoneinfo-legacy.py" "$WORK/zoneinfo64.txt" "$WORK/zoneinfo.txt"
command -v genrb >/dev/null || PATH="$(brew --prefix icu4c 2>/dev/null || true)/bin:$PATH"
command -v genrb >/dev/null || { brew install icu4c >/dev/null && PATH="$(brew --prefix icu4c)/bin:$PATH"; }
genrb -q --formatVersion 1 -d "$ISO/ICU/40" "$WORK/zoneinfo.txt"
[ -s "$ISO/ICU/40/zoneinfo.res" ] || { echo "genrb did not write zoneinfo.res" >&2; exit 1; }
cp "$HERE/update-icu-tz.py" "$ISO/update-icu-tz.py"
chmod 755 "$ISO/Install.command"
cp "$WORK/vim/LICENSE" "$ISO/LICENSE-VirtualIntelMac.txt"
cp "$HERE/README.md" "$ISO/ReadMe.md"
hdiutil makehybrid -quiet -hfs -iso -joliet -default-volume-name "UTM Guest Kit" -o "$WORK/GuestTools.iso" "$ISO"

mkdir -p "$OUT"
mv "$WORK/firmware/EFI.img" "$WORK/firmware/CODE.fd" "$WORK/firmware/VARS.fd" "$WORK/GuestTools.iso" "$OUT/"
mv "$WORK/firmware-leopard/EFI.img" "$OUT/EFI-Leopard.img"
cp "$WORK/firmware/BuildReceipt.plist" "$OUT/FirmwareReceipt.plist"
cp "$WORK/firmware-leopard/BuildReceipt.plist" "$OUT/FirmwareReceipt-Leopard.plist"
echo "$VIM_COMMIT" > "$OUT/VirtualIntelMac-commit.txt"
echo "==> Done: $OUT"
ls -l "$OUT"
