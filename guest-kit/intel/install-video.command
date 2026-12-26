#!/bin/sh
# Installs VirtualIntelMac's hardware video decoder (H.264 and, from 10.8 on, VideoToolbox's
# codecs) in the running guest: the Mac's own media engine decodes, through UTM's QEMU.
#
# From VirtualIntelMac 2.3.3 (MIT), the same files and steps as its host installer
# (StagePassthroughVideo):
#   10.6 - 10.13  VideoDecodeAcceleration.framework's binary is replaced.
#   10.8 - 10.13  VIMHardwareVideo.bundle is added, and VideoToolbox.framework's binary becomes
#                 a shim that registers it and keeps Apple's original beside it (VideoToolboS).
# Without the host side a program asking for hardware decoding is told there is none, as before.
#
# Usage: double-click (asks for your password), or: sudo sh Install-Video.command [--uninstall]
case "$(sw_vers -productVersion)" in
  10.6|10.6.*|10.7|10.7.*) VT=no; ALLOC=no ;;
  10.8|10.8.*)             VT=yes; ALLOC=no ;;
  10.9|10.9.*|10.10|10.10.*|10.11|10.11.*|10.12|10.12.*|10.13|10.13.*) VT=yes; ALLOC=yes ;;
  *) echo "This decoder is for Mac OS X 10.6 to 10.13; this Mac runs $(sw_vers -productVersion)."; exit 1 ;;
esac

if [ "$(id -u)" != 0 ]; then
  echo "Administrator password needed to change the video frameworks."
  exec sudo /bin/sh "$0" "$@"
fi
LOG="/Library/Logs/UTM Guest Kit Install.log"
if [ -z "${UTM_KIT_TRACED:-}" ]; then
  echo "=== $(date) $0 $*" >>"$LOG"
  UTM_KIT_TRACED=1 /bin/sh -x "$0" "$@" 2>>"$LOG"
  rc=$?
  [ "$rc" = 0 ] || echo "Video decoder install FAILED (status $rc). Details: $LOG"
  exit "$rc"
fi
set -e
SELF=$0   # the disc's root has links to the scripts: find the kit behind them
while [ -L "$SELF" ]; do
  LINK=$(readlink "$SELF")
  case "$LINK" in /*) SELF=$LINK ;; *) SELF=$(dirname "$SELF")/$LINK ;; esac
done
KIT=$(cd "$(dirname "$SELF")" && pwd)
VID="$KIT/Video"
FAT="$KIT/tlsfix-fat.py"
PY=/usr/bin/python
FWS=/System/Library/Frameworks
VDA="$FWS/VideoDecodeAcceleration.framework/Versions/A/VideoDecodeAcceleration"
VTB="$FWS/VideoToolbox.framework/Versions/A/VideoToolbox"
VTS="$FWS/VideoToolbox.framework/Versions/A/VideoToolboS"
PLUGIN=/Library/Video/Plug-Ins/VIMHardwareVideo.bundle
BACKUP="/Library/Application Support/UTM Intel Guest Kit/OriginalVideo/$(sw_vers -buildVersion)"

refresh_caches() {
  if [ -x /usr/bin/update_dyld_shared_cache ]; then
    echo "Updating the dyld shared cache (a few minutes)..."
    /usr/bin/update_dyld_shared_cache -force || echo "update_dyld_shared_cache failed; it is rebuilt at the next boot."
  fi
}

put() {   # put FILE TARGET: replace TARGET in one step
  cp "$1" "$2.utm-new"
  chown root:wheel "$2.utm-new"; chmod 755 "$2.utm-new"
  mv -f "$2.utm-new" "$2"
}

restore_original() {
  if [ -f "$BACKUP/VideoDecodeAcceleration" ]; then put "$BACKUP/VideoDecodeAcceleration" "$VDA"; fi
  if [ -f "$BACKUP/VideoToolbox" ]; then put "$BACKUP/VideoToolbox" "$VTB"; fi
  rm -f "$VTS"
  rm -rf "$PLUGIN"
}

installed() { grep -a -q VIM_PASSTHROUGH_VIDEO_ "$VDA"; }

if [ "${1:-}" = "--uninstall" ]; then
  installed || { echo "The video decoder is not installed."; exit 0; }
  [ -f "$BACKUP/VideoDecodeAcceleration" ] || { echo "No backup of Apple's originals: $BACKUP"; exit 1; }
  restore_original
  refresh_caches
  echo "Video decoder removed; Apple's original files are back. Restart this Mac."
  exit 0
fi

[ -f "$VID/VideoDecodeAcceleration" ] && [ -f "$FAT" ] || { echo "This kit has no video decoder."; exit 1; }
[ -x "$PY" ] || { echo "$PY is missing; the decoder cannot be assembled."; exit 1; }
[ -f "$VDA" ] || { echo "This system has no VideoDecodeAcceleration.framework (10.6.3 or later needed)."; exit 1; }
if installed; then
  echo "The video decoder is already installed. Run this script with --uninstall to remove it."
  exit 0
fi
if ! touch "$VDA.utm-write-test" 2>/dev/null; then
  echo "The system frameworks are not writable: System Integrity Protection is on. Restart into"
  echo "Recovery (Cmd-R, or the OpenCore menu), run:  csrutil disable   -- then run this again."
  exit 1
fi
rm -f "$VDA.utm-write-test"

# Apple's originals, kept once per build.
mkdir -p "$BACKUP"
[ -f "$BACKUP/VideoDecodeAcceleration" ] || cp -p "$VDA" "$BACKUP/VideoDecodeAcceleration"

W=$(mktemp -d /tmp/utm-video.XXXXXX)
trap 'rm -rf "$W"' EXIT
"$PY" "$FAT" merge "$VID/VideoDecodeAcceleration" "$BACKUP/VideoDecodeAcceleration" "$W/VideoDecodeAcceleration" other
if [ "$VT" = yes ]; then
  [ -f "$BACKUP/VideoToolbox" ] || cp -p "$VTB" "$BACKUP/VideoToolbox"
  "$PY" "$FAT" patch-id "$BACKUP/VideoToolbox" "$W/VideoToolboS" "$VTB" "$VTS"
  "$PY" "$FAT" merge "$VID/VideoToolbox" "$BACKUP/VideoToolbox" "$W/VideoToolbox" other
  # The new install name breaks Apple's signature. From Mavericks on, codesign finds its
  # codesign_allocate only in Xcode's tools: use the kit's.
  if [ "$ALLOC" = yes ]; then CODESIGN_ALLOCATE="$KIT/TLSFix/codesign_allocate"; export CODESIGN_ALLOCATE; fi
  /usr/bin/codesign --force --sign - "$W/VideoToolboS"
fi

# From here until the new files are proven to load, any failure puts Apple's originals back.
trap 'rc=$?; trap - EXIT; rm -rf "$W"; [ "$rc" = 0 ] || { echo "Putting the original files back."; restore_original; }; exit "$rc"' EXIT

put "$W/VideoDecodeAcceleration" "$VDA"
CHECK="$VDA"
if [ "$VT" = yes ]; then
  mkdir -p "$PLUGIN/Contents/MacOS"
  cp "$VID/VIMHardwareVideo.plist" "$PLUGIN/Contents/Info.plist"
  cp "$VID/VIMHardwareVideo" "$PLUGIN/Contents/MacOS/VIMHardwareVideo"
  chown -R root:wheel "$PLUGIN"; chmod -R a+rX,u+w,go-w "$PLUGIN"
  put "$W/VideoToolboS" "$VTS"
  put "$W/VideoToolbox" "$VTB"
  CHECK="$VDA $VTB"
fi
for f in $CHECK; do
  "$PY" -c 'import ctypes, sys; ctypes.CDLL(sys.argv[1])' "$f" || { echo "$f does not load."; exit 1; }
done

refresh_caches
echo "Video decoder installed. Restart this Mac."
echo "Undo: sudo sh \"$0\" --uninstall"
