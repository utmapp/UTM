#!/bin/sh
# UTM guest kit for Mac OS X 10.2 to 10.5 on PowerPC (helpers on 10.4 Tiger / 10.5 Leopard).
# Installs VirtualIntelMac's guest agent and text clipboard helper (MIT; UTM's PowerPC build),
# used by UTM's Clipboard Sharing through two PCI serial ports UTM adds to these VMs.
# Usage: double-click (asks for your password), or: sudo sh Install.command [--uninstall]
if [ "$(id -u)" != 0 ]; then
  echo "Administrator password needed to install the UTM guest helpers."
  exec sudo /bin/sh "$0" "$@"
fi
LOG="/Library/Logs/UTM Guest Kit Install.log"
if [ -z "${UTM_KIT_TRACED:-}" ]; then
  echo "=== $(date) $0 $*" >>"$LOG"
  UTM_KIT_TRACED=1 /bin/sh -x "$0" "$@" 2>>"$LOG"
  rc=$?
  [ "$rc" = 0 ] || echo "Installation FAILED (status $rc). Details: $LOG"
  exit "$rc"
fi
set -e
SELF=$0   # the disc's root has links to the scripts: find the kit behind them
while [ -L "$SELF" ]; do
  LINK=$(readlink "$SELF")
  case "$LINK" in /*) SELF=$LINK ;; *) SELF=$(dirname "$SELF")/$LINK ;; esac
done
KIT=$(cd "$(dirname "$SELF")" && pwd)
TOOLS="/Library/Application Support/Virtual Intel Mac/GuestTools"
PLIST=/Library/LaunchDaemons/com.utmapp.ppc-guest-agent.plist
case "$(sw_vers -productVersion)" in
  10.4|10.4.*|10.5|10.5.*) ;;
  10.2|10.2.*|10.3|10.3.*)
    # The helpers reach UTM through two PCI serial ports; these releases have no driver for them.
    echo "Mac OS X $(sw_vers -productVersion) has no PCI serial driver, which UTM's clipboard sharing"
    echo "needs: there is nothing to install. The display and the hardware cursor need no install."
    exit 0 ;;
  *) echo "This kit is for Mac OS X 10.2 to 10.5 on PowerPC; this Mac runs $(sw_vers -productVersion)."; exit 1 ;;
esac
[ "$(uname -p)" = powerpc ] || { echo "This kit is for PowerPC Macs."; exit 1; }

if [ "${1:-}" = "--uninstall" ]; then
  launchctl unload "$PLIST" 2>/dev/null || true
  rm -f "$PLIST" "$TOOLS/opengl-guest-agent" "$TOOLS/guest-clipboard" "$TOOLS/opengl-tiger-console"
  rm -rf /private/var/db/com.virtualintelmac.clipboard
  rm -rf "/Library/QuickTime/Ptolemy Video.component"
  /bin/sh "$KIT/update-zoneinfo.sh" "$KIT" "$TOOLS" --uninstall
  case "$(sw_vers -productVersion)" in
    10.4|10.4.*|10.5|10.5.*) /usr/bin/python "$KIT/update-icu-tz.py" "$KIT" "$TOOLS" --uninstall ;;
  esac
  case "$(sw_vers -productVersion)" in
    10.4|10.4.*) /usr/bin/python "$KIT/update-16x50.py" "$TOOLS" --uninstall ;;
  esac
  # Automatic sleep, as it was before the install
  if [ -f "$TOOLS/sleep-pref" ]; then
    pmset -a sleep "$(cat "$TOOLS/sleep-pref")" || true
    rm -f "$TOOLS/sleep-pref"
  fi
  # Perian's own setting, as it was before the install
  if [ -f "$TOOLS/perian-pref" ]; then
    read -r who before < "$TOOLS/perian-pref" || true
    if [ "$before" = unset ]; then
      sudo -u "$who" defaults delete org.perian.Perian PreferAppleCodecs 2>/dev/null || true
    else
      sudo -u "$who" defaults write org.perian.Perian PreferAppleCodecs -bool "$before"
    fi
    rm -f "$TOOLS/perian-pref"
  fi
  echo "UTM guest helpers removed."
  exit 0
fi

# The installer package installs the parts one by one: UTM_KIT_PARTS lists the ones to do
# (agent = clipboard helpers, video = H.264 component, tz = time zone rules); all by default.
want() { case " ${UTM_KIT_PARTS:-agent video tz} " in *" $1 "*) return 0 ;; esac; return 1; }

mkdir -p "$TOOLS"
chown root:admin "/Library/Application Support/Virtual Intel Mac" 2>/dev/null || true
if want agent; then
for f in opengl-guest-agent guest-clipboard opengl-tiger-console; do
  cp "$KIT/Payload/$f" "$TOOLS/$f"
  chown root:wheel "$TOOLS/$f"; chmod 755 "$TOOLS/$f"
  cmp -s "$KIT/Payload/$f" "$TOOLS/$f" || { echo "Verification failed: $f"; exit 1; }
done
launchctl unload "$PLIST" 2>/dev/null || true
cp "$KIT/Payload/com.utmapp.ppc-guest-agent.plist" "$PLIST"
chown root:wheel "$PLIST"; chmod 644 "$PLIST"
launchctl load "$PLIST"
# Tiger's own driver of the serial ports can panic the kernel on a Mac with two processors.
case "$(sw_vers -productVersion)" in
  10.4|10.4.*) /usr/bin/python "$KIT/update-16x50.py" "$TOOLS" ;;
esac
# As the Intel kit: Leopard does not go to sleep by itself. Sleep saves nothing in a VM, and
# Leopard keeps a host core busy after it. The Sleep menu item still works. (On Tiger the agent
# holds idle sleep off.) The value before the install is saved and --uninstall puts it back.
case "$(sw_vers -productVersion)" in
  10.5|10.5.*)
    if [ ! -f "$TOOLS/sleep-pref" ]; then
      before=$(pmset -g | awk '$1 == "sleep" { print $2; exit }')
      case "$before" in ''|*[!0-9]*) ;; *) echo "$before" > "$TOOLS/sleep-pref" ;; esac
    fi
    pmset -a sleep 0 || echo "Could not turn automatic sleep off." ;;
esac
fi
if want video; then
# H.264 decoded by the host Mac (QEMU host-video). Where the host does not answer, the component
# does not register and Apple's decoder plays as before.
rm -rf "/Library/QuickTime/Ptolemy Video.component"
mkdir -p /Library/QuickTime
cp -R "$KIT/Payload/Ptolemy Video.component" /Library/QuickTime/
chown -R root:wheel "/Library/QuickTime/Ptolemy Video.component"
chmod -R go-w "/Library/QuickTime/Ptolemy Video.component"
# Perian decodes H.264 itself and QuickTime asks it first. Its own "PreferAppleCodecs" setting
# makes it leave H.264 (and MPEG-4) to the other decoders, so the host's comes first. Kept per
# user: the value before the install is saved and --uninstall puts it back.
WHO=${SUDO_USER:-$(stat -f %Su /dev/console)}
if [ -d /Library/QuickTime/Perian.component ] || [ -d "/Users/$WHO/Library/QuickTime/Perian.component" ]; then
  if [ ! -f "$TOOLS/perian-pref" ]; then
    before=$(sudo -u "$WHO" defaults read org.perian.Perian PreferAppleCodecs 2>/dev/null) || before=unset
    case "$before" in 1) before=YES ;; 0) before=NO ;; esac
    echo "$WHO $before" > "$TOOLS/perian-pref"
  fi
  sudo -u "$WHO" defaults write org.perian.Perian PreferAppleCodecs -bool YES
  echo "Perian found: H.264 and MPEG-4 are left to the host decoder (Perian's \"prefer Apple codecs\")."
fi
fi
if want tz; then
# Current time zone rules (e.g. Brazil without daylight saving time since 2019): the IANA files
# and ICU's data, which CoreFoundation (the menu bar clock) formats the time with.
/bin/sh "$KIT/update-zoneinfo.sh" "$KIT" "$TOOLS"
case "$(sw_vers -productVersion)" in
  10.4|10.4.*|10.5|10.5.*) /usr/bin/python "$KIT/update-icu-tz.py" "$KIT" "$TOOLS" ;;
esac
fi
echo "Installed. In UTM, turn on Sharing -> Clipboard Sharing for this VM; text is copied"
echo "both ways once you are logged in."
if want video || want tz; then
  echo "Restart this Mac: running programs (the menu bar clock, QuickTime) load the new time zone"
  echo "rules and the video decoder only when they start."
elif [ -f "$TOOLS/16x50-original" ]; then
  echo "Restart this Mac: it loads the fixed serial driver only when it starts."
fi
echo "Undo with: sudo sh \"$0\" --uninstall"
