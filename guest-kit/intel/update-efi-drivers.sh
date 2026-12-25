#!/bin/sh
# Puts this kit's display drivers (VMsvga2.kext, VMsvga2Accel.kext) into the VM's OpenCore disk.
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
[ "$MODE" = --uninstall ] && rm -rf "$SAVED"
sync
[ "$changed" = 0 ] || echo "EFI drivers updated (OpenCore disk $MOUNTED)."
