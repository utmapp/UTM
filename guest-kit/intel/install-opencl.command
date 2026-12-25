#!/bin/sh
# Installs VirtualIntelMac's OpenCL in the running guest: programs get the host Mac's GPU as an
# OpenCL device, through UTM's QEMU. Apple's own OpenCL stays for the CPU device.
#
# From VirtualIntelMac 2.3.3 (MIT), the same files and steps as its host installer, for Mac OS X
# 10.6 to 10.14: OpenCL.framework's binary is replaced, and Apple's is kept beside it (OpenCS),
# where the new one loads it from. Needs the graphics drivers of this kit.
#
# Usage: double-click (asks for your password), or: sudo sh Install-OpenCL.command [--uninstall]
case "$(sw_vers -productVersion)" in
  10.6|10.6.*)                             SHIM=OpenCL-10.6; ALLOC=no ;;
  10.7|10.7.*|10.8|10.8.*)                 SHIM=OpenCL; ALLOC=no ;;
  10.9|10.9.*|10.1[0-4]|10.1[0-4].*)       SHIM=OpenCL; ALLOC=yes ;;
  *) echo "This OpenCL is for Mac OS X 10.6 to 10.14; this Mac runs $(sw_vers -productVersion)."; exit 1 ;;
esac

if [ "$(id -u)" != 0 ]; then
  echo "Administrator password needed to change the OpenCL framework."
  exec sudo /bin/sh "$0" "$@"
fi
LOG="/Library/Logs/UTM Guest Kit Install.log"
if [ -z "${UTM_KIT_TRACED:-}" ]; then
  echo "=== $(date) $0 $*" >>"$LOG"
  UTM_KIT_TRACED=1 /bin/sh -x "$0" "$@" 2>>"$LOG"
  rc=$?
  [ "$rc" = 0 ] || echo "OpenCL install FAILED (status $rc). Details: $LOG"
  exit "$rc"
fi
set -e
SELF=$0   # the disc's root has links to the scripts: find the kit behind them
while [ -L "$SELF" ]; do
  LINK=$(readlink "$SELF")
  case "$LINK" in /*) SELF=$LINK ;; *) SELF=$(dirname "$SELF")/$LINK ;; esac
done
KIT=$(cd "$(dirname "$SELF")" && pwd)
CL="$KIT/OpenCL"
FAT="$KIT/tlsfix-fat.py"
PY=/usr/bin/python
FW=/System/Library/Frameworks/OpenCL.framework/Versions/A
BACKUP="/Library/Application Support/UTM Intel Guest Kit/OriginalOpenCL/$(sw_vers -buildVersion)"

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
  put "$BACKUP/OpenCL" "$FW/OpenCL"
  rm -f "$FW/OpenCS"
}

installed() { grep -a -q VIM_PASSTHROUGH_OPENCL_ "$FW/OpenCL"; }

if [ "${1:-}" = "--uninstall" ]; then
  installed || { echo "This OpenCL is not installed."; exit 0; }
  [ -f "$BACKUP/OpenCL" ] || { echo "No backup of Apple's original: $BACKUP"; exit 1; }
  restore_original
  refresh_caches
  echo "OpenCL removed; Apple's original file is back. Restart this Mac."
  exit 0
fi

[ -f "$CL/$SHIM" ] && [ -f "$FAT" ] || { echo "This kit has no OpenCL."; exit 1; }
[ -x "$PY" ] || { echo "$PY is missing; OpenCL cannot be assembled."; exit 1; }
[ -f "$FW/OpenCL" ] || { echo "This system has no OpenCL.framework."; exit 1; }
# Programs that draw OpenCL results (Photo Booth, through Quartz Composer) ask the OpenGL context for
# its share group. OpenGL engines from kits before VirtualIntelMac 2.3.3 have none to give, and those
# programs then show a black picture.
GLB=/System/Library/Frameworks/OpenGL.framework/Versions/A/Resources/GLEngine.bundle
if ! cat "$GLB/GLEngine" "$GLB/GLEnginePassthrough" 2>/dev/null | grep -a -q VIMOpenCLRegisterGLShareGroup; then
  echo "Install this kit's graphics drivers first (Install.command), restart, then run this again:"
  echo "the OpenGL driver on this Mac is missing or older than this OpenCL."
  exit 1
fi
if installed; then
  echo "This OpenCL is already installed. Run this script with --uninstall to remove it."
  exit 0
fi
if ! touch "$FW/OpenCL.utm-write-test" 2>/dev/null; then
  echo "The system frameworks are not writable: System Integrity Protection is on. Restart into"
  echo "Recovery (Cmd-R, or the OpenCore menu), run:  csrutil disable   -- then run this again."
  exit 1
fi
rm -f "$FW/OpenCL.utm-write-test"

# Apple's original, kept once per build.
mkdir -p "$BACKUP"
[ -f "$BACKUP/OpenCL" ] || cp -p "$FW/OpenCL" "$BACKUP/OpenCL"

W=$(mktemp -d /tmp/utm-opencl.XXXXXX)
trap 'rm -rf "$W"' EXIT
"$PY" "$FAT" patch-id "$BACKUP/OpenCL" "$W/OpenCS" "$FW/OpenCL" "$FW/OpenCS"
"$PY" "$FAT" merge "$CL/$SHIM" "$BACKUP/OpenCL" "$W/OpenCL" other
# The new install name breaks Apple's signature. From Mavericks on, codesign finds its
# codesign_allocate only in Xcode's tools: use the kit's.
if [ "$ALLOC" = yes ]; then
  cp "$CL/codesign_allocate" "$W/"; chmod 755 "$W/codesign_allocate"
  CODESIGN_ALLOCATE="$W/codesign_allocate"; export CODESIGN_ALLOCATE
fi
/usr/bin/codesign --force --sign - "$W/OpenCS"

# From here until the new files are proven to load, any failure puts Apple's original back.
trap 'rc=$?; trap - EXIT; rm -rf "$W"; [ "$rc" = 0 ] || { echo "Putting the original file back."; restore_original; }; exit "$rc"' EXIT

put "$W/OpenCS" "$FW/OpenCS"
put "$W/OpenCL" "$FW/OpenCL"
for f in "$FW/OpenCS" "$FW/OpenCL"; do
  "$PY" -c 'import ctypes, sys; ctypes.CDLL(sys.argv[1])' "$f" || { echo "$f does not load."; exit 1; }
done

refresh_caches
echo "OpenCL installed. Restart this Mac."
echo "Undo: sudo sh \"$0\" --uninstall"
