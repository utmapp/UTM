#!/bin/sh
# Puts this kit's display drivers (VMsvga2.kext, VMsvga2Accel.kext) into the VM's OpenCore disk,
# and on Snow Leopard 10.6.7+ and Lion VirtualIntelMac's serial port startup lock.
# OpenCore loads them from its EFI partition, not from /System/Library/Extensions, so installing
# the kit in Mac OS X alone left a VM on the drivers of the kit it was made with. Only the drivers
# OpenCore loads for this kernel (config.plist Kernel -> Add) are replaced; the rest of the disk,
# its config.plist and the Mac's identity stay as they are. Replaced drivers are kept once, for
# --uninstall. Run as root by Install.command (and by the package installer's postinstall):
#   update-efi-drivers.sh KIT_DIR STATE_DIR [--uninstall]
# Exit 0: nothing to do or done (prints "EFI drivers updated" when it changed the disk).
set -e
KIT=$1; STATE=$2; MODE=${3:-}
PB=/usr/libexec/PlistBuddy
N=$(uname -r | cut -d. -f1)
FW="$KIT/Firmware"
SAVED="$STATE/OriginalEFIDrivers"
# Leopard boots its own OpenCore disk (EFI-Leopard.img); every later guest the generic one.
if [ "$N" = 9 ]; then SET="$FW/Leopard"; else SET="$FW/Generic"; fi
[ "$MODE" = --uninstall ] || [ -d "$SET" ] || { echo "This kit has no EFI drivers; EFI not updated."; exit 0; }

MP=$(mktemp -d /tmp/utm-efi.XXXXXX)
MOUNTED=
cleanup() {
  [ -n "$MOUNTED" ] && diskutil unmount "$MP" >/dev/null 2>&1 || true
  rmdir "$MP" 2>/dev/null || true
}
trap cleanup EXIT

# The OpenCore disk: the EFI partition holding EFI/OC/config.plist.
for part in $(diskutil list | awk '$2 == "EFI" { print $NF }'); do
  diskutil mount -mountPoint "$MP" "$part" >/dev/null 2>&1 || continue
  if [ -f "$MP/EFI/OC/config.plist" ] && [ -f "$MP/EFI/OC/OpenCore.efi" ]; then
    MOUNTED=$part; break
  fi
  diskutil unmount "$MP" >/dev/null 2>&1 || true
done
[ -n "$MOUNTED" ] || { echo "No OpenCore disk found; EFI drivers not updated."; exit 0; }
CFG="$MP/EFI/OC/config.plist"
KX="$MP/EFI/OC/Kexts"

kmajor() { echo "${1:-}" | cut -d. -f1; }
# The display drivers OpenCore loads for this kernel, as paths under EFI/OC/Kexts.
targets() {
  i=0
  while path=$($PB -c "Print :Kernel:Add:$i:BundlePath" "$CFG" 2>/dev/null); do
    on=$($PB -c "Print :Kernel:Add:$i:Enabled" "$CFG" 2>/dev/null || echo false)
    lo=$(kmajor "$($PB -c "Print :Kernel:Add:$i:MinKernel" "$CFG" 2>/dev/null || true)")
    hi=$(kmajor "$($PB -c "Print :Kernel:Add:$i:MaxKernel" "$CFG" 2>/dev/null || true)")
    i=$((i + 1))
    case "${path##*/}" in VMsvga2.kext|VMsvga2Accel.kext) ;; *) continue ;; esac
    [ "$on" = true ] || continue
    [ -z "$lo" ] || [ "$lo" -le "$N" ] || continue
    [ -z "$hi" ] || [ "$hi" -ge "$N" ] || continue
    echo "$path"
  done
}

# FAT has no extended attributes: never copy AppleDouble ._ files onto it.
COPYFILE_DISABLE=1; export COPYFILE_DISABLE
put() { # $1 = source bundle, $2 = destination bundle on the EFI partition
  rm -rf "$2"
  mkdir -p "$(dirname "$2")"
  cp -R "$1" "$2"
  find "$2" -name '._*' -exec rm -f {} + 2>/dev/null || true
  rm -f "$(dirname "$2")/._${2##*/}"
  diff -rq "$1" "$2" >/dev/null || { echo "Verification failed: EFI $2"; exit 1; }
}

changed=0
for path in $(targets); do
  dest="$KX/$path"
  if [ "$MODE" = --uninstall ]; then
    [ -d "$SAVED/$path" ] || continue
    put "$SAVED/$path" "$dest"
    changed=1
    continue
  fi
  # This kit's driver at the same path, else this kernel's one (an older VM's disk keeps its
  # drivers at the top of Kexts).
  src="$SET/$path"
  [ -d "$src" ] || src="$SET/Darwin$N/${path##*/}"
  [ "$N" = 9 ] && [ ! -d "$src" ] && src="$SET/${path##*/}"
  [ -d "$src" ] || { echo "This kit has no ${path##*/} for Darwin $N; $path left as it is."; continue; }
  diff -rq "$src" "$dest" >/dev/null 2>&1 && continue
  if [ -d "$dest" ] && [ ! -d "$SAVED/$path" ]; then
    mkdir -p "$(dirname "$SAVED/$path")"
    cp -R "$dest" "$SAVED/$path"
  fi
  put "$src" "$dest"
  changed=1
done

# VirtualIntelMac's VIMSerialStartup: Snow Leopard and Lion start the two serial ports at the same
# time and can lose one device node; without /dev/cu.serial1 the clipboard never connects. It is a
# new driver, so the VM's config.plist gets an entry for it. Its libraries must be in the entries
# OpenCore forces for this kernel, as in every disk made by these kits.
LOCK=VIMSerialStartup.kext
MARK="$STATE/SerialStartupAdded"
serial_kernel() { # 10.7.3 ... 11.99.99
  case $N in 11) return 0 ;; 10) ;; *) return 1 ;; esac
  uname -r | awk -F. '{ exit !($2 > 7 || ($2 == 7 && $3 >= 3)) }'
}
lock_entry() { # index of the kext's entry in config.plist
  i=0
  while path=$($PB -c "Print :Kernel:Add:$i:BundlePath" "$1" 2>/dev/null); do
    [ "$path" = "$LOCK" ] && { echo "$i"; return 0; }
    i=$((i + 1))
  done
  return 1
}
has_serial_family() {
  i=0
  while id=$($PB -c "Print :Kernel:Force:$i:Identifier" "$CFG" 2>/dev/null); do
    [ "$id" = com.apple.iokit.IOSerialFamily ] && return 0
    i=$((i + 1))
  done
  return 1
}
put_config() { # $1 = edited copy: checked, then swapped in
  plutil -lint "$1" >/dev/null
  cp "$1" "$CFG.new"
  cmp -s "$1" "$CFG.new" || { echo "Verification failed: EFI config.plist"; rm -f "$CFG.new"; exit 1; }
  mv -f "$CFG.new" "$CFG"
  rm -f "$1"
}
if [ "$MODE" = --uninstall ]; then
  if [ -f "$MARK" ]; then
    if at=$(lock_entry "$CFG"); then
      NEW=$(mktemp /tmp/utm-config.XXXXXX); cp "$CFG" "$NEW"
      $PB -c "Delete :Kernel:Add:$at" "$NEW"
      put_config "$NEW"
    fi
    rm -rf "$KX/$LOCK" "$MARK"
    changed=1
  fi
elif serial_kernel && [ -d "$SET/$LOCK" ] && has_serial_family; then
  if ! diff -rq "$SET/$LOCK" "$KX/$LOCK" >/dev/null 2>&1; then
    put "$SET/$LOCK" "$KX/$LOCK"
    changed=1
  fi
  if ! lock_entry "$CFG" >/dev/null; then
    n=0
    while $PB -c "Print :Kernel:Add:$n:BundlePath" "$CFG" >/dev/null 2>&1; do n=$((n + 1)); done
    NEW=$(mktemp /tmp/utm-config.XXXXXX); cp "$CFG" "$NEW"
    E=":Kernel:Add:$n"
    $PB -c "Add $E dict" -c "Add $E:Arch string x86_64" -c "Add $E:BundlePath string $LOCK" \
      -c "Add $E:Comment string Serialize native PC UART publication" -c "Add $E:Enabled bool true" \
      -c "Add $E:ExecutablePath string Contents/MacOS/VIMSerialStartup" \
      -c "Add $E:MaxKernel string 11.99.99" -c "Add $E:MinKernel string 10.7.3" \
      -c "Add $E:PlistPath string Contents/Info.plist" "$NEW"
    put_config "$NEW"
    mkdir -p "$STATE"; touch "$MARK"
    changed=1
  fi
fi
[ "$MODE" = --uninstall ] && rm -rf "$SAVED"
sync
[ "$changed" = 0 ] || echo "EFI drivers updated (OpenCore disk $MOUNTED)."
