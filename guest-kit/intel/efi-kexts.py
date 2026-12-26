#!/usr/bin/env python3
"""Copy the display drivers (VMsvga2.kext, VMsvga2Accel.kext) and VirtualIntelMac's serial port
startup lock (VIMSerialStartup.kext, Snow Leopard and Lion) out of a built OpenCore disk.

The guest kit's installer puts them into the VM's own OpenCore disk (update-efi-drivers.sh),
so a VM made with an earlier kit gets the drivers of this one. They are taken from the disk
image the kit just built, so they carry the same Info.plist edits as a new VM's disk.

Usage: efi-kexts.py --vim VIM_CHECKOUT EFI.img OUTPUT_DIR
Writes OUTPUT_DIR/<path under EFI/OC/Kexts>/VMsvga2*.kext (e.g. Darwin13/VMsvga2.kext).
"""
import argparse
import runpy
import struct
from pathlib import Path

DRIVERS = ('vmsvga2.kext', 'vmsvga2accel.kext', 'vimserialstartup.kext')
DIR, VOLUME_LABEL = 0x10, 0x08


def children(fat, cluster):
    for name, _off, first, size, attributes, _short in fat.entries(cluster):
        if name in ('.', '..') or attributes & VOLUME_LABEL:
            continue
        yield name, first, size, attributes


def read_file(fat, first, size):
    if not size:
        return b''
    return b''.join(fat.data[fat.offset(c):fat.offset(c) + fat.cluster] for c in fat.chain(first))[:size]


def copy_tree(fat, cluster, dest):
    dest.mkdir(parents=True)
    for name, first, size, attributes in children(fat, cluster):
        if attributes & DIR:
            copy_tree(fat, first, dest / name)
        else:
            (dest / name).write_bytes(read_file(fat, first, size))


def find_drivers(fat, cluster, rel, out, found):
    for name, first, _size, attributes in children(fat, cluster):
        if not attributes & DIR:
            continue
        if name.lower() in DRIVERS:
            copy_tree(fat, first, out / rel / name)
            found.append(str(rel / name))
        else:
            find_drivers(fat, first, rel / name, out, found)


def efi_partition(data):
    """The FAT volume: the whole image, or the first partition of a GPT disk (make-efi-disk.py)."""
    if data[512:520] != b'EFI PART':
        return data
    entries = struct.unpack_from('<Q', data, 512 + 72)[0] * 512
    first, last = struct.unpack_from('<QQ', data, entries + 32)
    return data[first * 512:(last + 1) * 512]


def main():
    ap = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    ap.add_argument('--vim', type=Path, required=True, help='VirtualIntelMac checkout (Source/ inside)')
    ap.add_argument('image', type=Path)
    ap.add_argument('output', type=Path)
    a = ap.parse_args()
    if a.output.exists():
        ap.error('Use a new output directory')
    FAT32 = runpy.run_path(str(a.vim / 'Source/scripts/efi-fat32.py'))['FAT32']
    fat = FAT32(bytearray(efi_partition(a.image.read_bytes())))
    found = []
    find_drivers(fat, fat.directory(['EFI', 'OC', 'Kexts']), Path(), a.output, found)
    if not found:
        raise SystemExit('No display drivers in ' + str(a.image))
    for path in sorted(found):
        print('   ', path)


if __name__ == '__main__':
    main()
