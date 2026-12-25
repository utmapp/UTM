#!/bin/sh
# Installs VirtualIntelMac's TLSFix (modern HTTPS/TLS 1.3 for Safari, Terminal and apps that use
# Security.framework) into this Mac OS X 10.4 Tiger ... 10.13 High Sierra guest.
#
# TLSFix (VirtualIntelMac 2.3.3, MIT; derived from ObscureMosquito/TLSFix) replaces
# Security.framework's binary with a shim that keeps Apple's original beside it as "SecuritS"
# (same layout and steps as VirtualIntelMac's host installer, StageTLSFix), adds a current
# root certificate bundle, and, on Tiger ... Lion, Mountain Lion and High Sierra, puts a
# LibreSSL curl behind /usr/bin/curl. VirtualIntelMac does this offline on the guest's disk;
# this script does it from inside the running guest.
#
# Needs: SIP off on 10.11 and later (boot Recovery, "csrutil disable"). If AquaTransport is
# installed, run its uninstaller first: both replace Security.framework's behaviour.
# Usage: double-click (asks for your password), or: sudo sh Install-TLSFix.command [--uninstall]
case "$(sw_vers -productVersion)" in
  10.4|10.4.*)   GUEST=tiger ;;
  10.5|10.5.*)   GUEST=leopard ;;
  10.6|10.6.*)   GUEST=snowleopard ;;
  10.7|10.7.*)   GUEST=lion ;;
  10.8|10.8.*)   GUEST=mountainlion ;;
  10.9|10.9.*)   GUEST=mavericks ;;
  10.10|10.10.*) GUEST=yosemite ;;
  10.11|10.11.*) GUEST=elcapitan ;;
  10.12|10.12.*) GUEST=sierra ;;
  10.13|10.13.*) GUEST=highsierra ;;
  *) echo "TLSFix is for Mac OS X 10.4 to 10.13; this Mac runs $(sw_vers -productVersion)."; exit 1 ;;
esac

if [ "$(id -u)" != 0 ]; then
  echo "Administrator password needed to change Security.framework."
  exec sudo /bin/sh "$0" "$@"
fi
LOG="/Library/Logs/UTM Guest Kit Install.log"
if [ -z "${UTM_KIT_TRACED:-}" ]; then
  echo "=== $(date) $0 $*" >>"$LOG"
  UTM_KIT_TRACED=1 /bin/sh -x "$0" "$@" 2>>"$LOG"
  rc=$?
  [ "$rc" = 0 ] || echo "TLSFix FAILED (status $rc). Details: $LOG"
  exit "$rc"
fi
set -e
SELF=$0   # the disc's root has links to the scripts: find the kit behind them
while [ -L "$SELF" ]; do
  LINK=$(readlink "$SELF")
  case "$LINK" in /*) SELF=$LINK ;; *) SELF=$(dirname "$SELF")/$LINK ;; esac
done
KIT=$(cd "$(dirname "$SELF")" && pwd)
TLS="$KIT/TLSFix"
FAT="$KIT/tlsfix-fat.py"
FW=/System/Library/Frameworks/Security.framework/Versions/A
SEC="$FW/Security"
SECS="$FW/SecuritS"
RES="$FW/Resources"
OLDID=/System/Library/Frameworks/Security.framework/Versions/A/Security
NEWID=/System/Library/Frameworks/Security.framework/Versions/A/SecuritS
STATE="/Library/Application Support/UTM Intel Guest Kit"
BUILD=$(sw_vers -buildVersion)
BACKUP="$STATE/OriginalSecurity/$BUILD"
PY=/usr/bin/python

case "$GUEST" in
  tiger)   SHIM=Security-10.4; CURL=curl-libressl-10.4; WRAP=curl-wrapper-10.4 ;;
  leopard) SHIM=Security-10.5; CURL=curl-libressl-10.4; WRAP=curl-wrapper-10.4 ;;
  *)       SHIM=Security;      CURL=curl-libressl;      WRAP=curl-wrapper ;;
esac
case "$GUEST" in
  tiger|leopard|snowleopard|lion|mountainlion|highsierra) SWAP_CURL=yes ;;
  *) SWAP_CURL=no ;;
esac
# Tiger and Leopard predate ad-hoc code signing of system libraries.
case "$GUEST" in tiger|leopard) SIGN=no ;; *) SIGN=yes ;; esac

refresh_caches() {
  if [ -x /usr/bin/update_dyld_shared_cache ]; then
    echo "Updating the dyld shared cache (a few minutes)..."
    /usr/bin/update_dyld_shared_cache -force || echo "update_dyld_shared_cache failed; it is rebuilt at the next boot."
  fi
}

restore_original() {
  [ -f "$BACKUP/Security" ] || { echo "No backup of the original Security binary for build $BUILD: $BACKUP"; return 1; }
  cp -p "$BACKUP/Security" "$FW/Security.restore"
  mv -f "$FW/Security.restore" "$SEC"
  rm -f "$SECS" "$RES/VIMTLSFixCA.pem" "$RES/VIMTLSFixEnabled"
  if [ -f /usr/bin/curl.vim-stock ]; then
    mv -f /usr/bin/curl.vim-stock /usr/bin/curl
    rm -f /usr/bin/curl.vim-libressl
  fi
}

if [ "${1:-}" = "--uninstall" ]; then
  [ -f "$RES/VIMTLSFixEnabled" ] || { echo "TLSFix is not installed."; exit 0; }
  restore_original
  refresh_caches
  echo "TLSFix removed; Apple's original Security.framework binary is back. Restart this Mac."
  exit 0
fi

[ -f "$TLS/$SHIM" ] && [ -f "$TLS/cacert.pem" ] && [ -f "$FAT" ] || { echo "This kit has no TLSFix payload."; exit 1; }
[ -x "$PY" ] || { echo "$PY is missing; TLSFix cannot be assembled."; exit 1; }

if [ -f "$RES/VIMTLSFixEnabled" ] && [ -f "$SECS" ]; then
  echo "TLSFix is already installed. Run this script with --uninstall to remove it."
  exit 0
fi
if [ -d /usr/share/aquatransport ] || grep -a -q aquatransport "$SEC"; then
  echo "AquaTransport is installed. Run its uninstaller first and restart: it and TLSFix both"
  echo "change how Security.framework talks to servers, and the shim here would copy its hook."
  exit 1
fi
if [ -f "$SECS" ] && [ ! -f "$BACKUP/Security" ]; then
  echo "Security.framework was already replaced by another installer ($SECS exists) and there is"
  echo "no backup of Apple's original here. Nothing was changed."
  exit 1
fi
# The write itself is the test: csrutil's report also says "enabled" for parts of SIP that do
# not matter here when an OpenCore configuration turns only some of them off.
if ! touch "$FW/.utm-write-test" 2>/dev/null; then
  echo "Security.framework is not writable: System Integrity Protection is on. Restart into"
  echo "Recovery (Cmd-R, or the OpenCore menu), run:  csrutil disable   -- then run this again."
  exit 1
fi
rm -f "$FW/.utm-write-test"

# Apple's original binary, kept once per build: the source for the shim's merge and for --uninstall.
mkdir -p "$BACKUP"
[ -f "$BACKUP/Security" ] || cp -p "$SEC" "$BACKUP/Security"

W=$(mktemp -d /tmp/utm-tlsfix.XXXXXX)
trap 'rm -rf "$W"' EXIT
"$PY" "$FAT" patch-id "$BACKUP/Security" "$W/SecuritS" "$OLDID" "$NEWID"
if [ "$GUEST" = tiger ]; then MODE=tiger; else MODE=other; fi
"$PY" "$FAT" merge "$TLS/$SHIM" "$BACKUP/Security" "$W/Security" "$MODE"
# The new install name breaks Apple's signature on SecuritS. The shim's slices come signed from
# VirtualIntelMac and the PowerPC ones keep Apple's signature, so the merged file is left alone.
if [ "$SIGN" = yes ]; then
  # From Mavericks on, codesign finds its codesign_allocate only in Xcode's tools: use the kit's.
  case "$GUEST" in
    snowleopard|lion|mountainlion) ;;
    *) CODESIGN_ALLOCATE="$TLS/codesign_allocate"; export CODESIGN_ALLOCATE ;;
  esac
  /usr/bin/codesign --force --sign - "$W/SecuritS"
fi

# From here until the new framework is proven to load, any failure puts Apple's original back.
trap 'rc=$?; trap - EXIT; rm -rf "$W"; [ "$rc" = 0 ] || { echo "Putting the original files back."; restore_original; }; exit "$rc"' EXIT

cp "$W/SecuritS" "$FW/SecuritS.new"
chown root:wheel "$FW/SecuritS.new"; chmod 755 "$FW/SecuritS.new"
mv -f "$FW/SecuritS.new" "$SECS"
cp "$W/Security" "$FW/Security.new"
chown root:wheel "$FW/Security.new"; chmod 755 "$FW/Security.new"
mv -f "$FW/Security.new" "$SEC"
mkdir -p "$RES"
cp "$TLS/cacert.pem" "$RES/VIMTLSFixCA.pem"
chown root:wheel "$RES/VIMTLSFixCA.pem"; chmod 644 "$RES/VIMTLSFixCA.pem"
: >"$RES/VIMTLSFixEnabled"
chown root:wheel "$RES/VIMTLSFixEnabled"; chmod 644 "$RES/VIMTLSFixEnabled"

# A new process must load the shim and still reach Apple's original through SecuritS.
if ! /usr/bin/security list-keychains >/dev/null 2>&1; then
  echo "The patched Security.framework does not load."
  exit 1
fi

if [ "$SWAP_CURL" = yes ] && [ -f "$TLS/$CURL" ] && [ -f "$TLS/$WRAP" ] && [ -f /usr/bin/curl ]; then
  [ -f /usr/bin/curl.vim-stock ] || cp -p /usr/bin/curl /usr/bin/curl.vim-stock
  cp "$TLS/$CURL" /usr/bin/curl.vim-libressl
  cp "$TLS/$WRAP" /usr/bin/curl.new
  chown root:wheel /usr/bin/curl.vim-libressl /usr/bin/curl.new
  chmod 755 /usr/bin/curl.vim-libressl /usr/bin/curl.new
  mv -f /usr/bin/curl.new /usr/bin/curl
fi

refresh_caches
echo "TLSFix installed. Restart this Mac, then try https://www.apple.com in Safari."
echo "Undo: sudo sh \"$0\" --uninstall"
