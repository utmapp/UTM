#!/usr/bin/python
# Mach-O helper for install-tlsfix.command, run inside the guest where lipo and
# install_name_tool (Xcode) do not exist. Python 2.3 (Tiger) through Python 3.
#
# Port of two helpers of VirtualIntelMac 2.3.3 (MIT), Source/tools/HostInstall/
# install-worker.m: PatchDylibIDAllSlices and MachODataMergingPowerPCSlices, plus the
# slice selection of StageTLSFix.
#
#   tlsfix-fat.py patch-id IN OUT OLD NEW
#       Copy IN to OUT with the LC_ID_DYLIB path OLD replaced by NEW (same length) in every
#       slice. Fails unless every slice had it.
#   tlsfix-fat.py merge SHIM ORIG OUT tiger|other
#       Build OUT, the replacement framework binary: SHIM's slices, plus the PowerPC slices
#       of ORIG so Rosetta applications still load it. Like StageTLSFix, outside Tiger an
#       i386 slice is taken from ORIG when SHIM has none, and dropped when ORIG has none.
import struct
import sys

PY3 = sys.version_info[0] >= 3


def B(text):
    if PY3:
        return text.encode('latin-1')
    return text


FAT_MAGIC = B('\xca\xfe\xba\xbe')
CPU_I386 = 7
CPU_PPC = 0x12
CPU_PPC64 = 0x01000012
LC_ID_DYLIB = 0xd
MACHO = {
    B('\xfe\xed\xfa\xce'): ('>', 28),
    B('\xfe\xed\xfa\xcf'): ('>', 32),
    B('\xce\xfa\xed\xfe'): ('<', 28),
    B('\xcf\xfa\xed\xfe'): ('<', 32),
}


def read(path):
    f = open(path, 'rb')
    try:
        return f.read()
    finally:
        f.close()


def write(path, data):
    f = open(path, 'wb')
    try:
        f.write(data)
    finally:
        f.close()


def fail(message):
    sys.stderr.write('tlsfix-fat: %s\n' % message)
    sys.exit(1)


def slices(data):
    """[(cpu, sub, align, bytes)] for a fat file, or the one slice of a thin Mach-O."""
    if data[0:4] == FAT_MAGIC:
        count = struct.unpack('>I', data[4:8])[0]
        out = []
        for i in range(count):
            cpu, sub, off, size, align = struct.unpack('>5I', data[8 + i * 20:28 + i * 20])
            if size == 0 or off + size > len(data):
                fail('fat slice %d is out of range' % i)
            out.append((cpu, sub, align, data[off:off + size]))
        return out
    layout = MACHO.get(data[0:4])
    if layout is None:
        fail('not a Mach-O file')
    cpu, sub = struct.unpack(layout[0] + '2I', data[4:12])
    return [(cpu, sub & 0x7fffffff, 12, data)]


def build(parts):
    """Fat file of [(cpu, sub, align, bytes)]; a single slice is written thin."""
    if len(parts) == 1:
        return parts[0][3]
    out = struct.pack('>2I', 0xcafebabe, len(parts)) + B('\0') * (len(parts) * 20)
    table = []
    for cpu, sub, align, blob in parts:
        if align < 12:
            align = 12
        if align > 14:
            align = 14
        page = 1 << align
        out = out + B('\0') * ((page - len(out) % page) % page)
        table.append(struct.pack('>5I', cpu, sub, len(out), len(blob), align))
        out = out + blob
    return out[0:8] + B('').join(table) + out[8 + len(parts) * 20:]


def patch_id(blob, old, new):
    layout = MACHO.get(blob[0:4])
    if layout is None:
        fail('slice is not a Mach-O')
    order, header = layout
    ncmds, sizeofcmds = struct.unpack(order + '2I', blob[16:24])
    off = header
    for i in range(ncmds):
        cmd, size = struct.unpack(order + '2I', blob[off:off + 8])
        if cmd == LC_ID_DYLIB:
            name = struct.unpack(order + 'I', blob[off + 8:off + 12])[0]
            start = off + name
            end = blob.find(B('\0'), start, off + size)
            if end < 0:
                fail('unterminated install name')
            if blob[start:end] == old:
                return blob[0:start] + new + blob[end:], True
            return blob, False
        if size < 8:
            fail('corrupt load command')
        off = off + size
    return blob, False


def cmd_patch_id(src, dst, old, new):
    old, new = B(old), B(new)
    if len(old) != len(new):
        fail('OLD and NEW must have the same length')
    parts = slices(read(src))
    done = []
    for cpu, sub, align, blob in parts:
        blob, hit = patch_id(blob, old, new)
        if not hit:
            fail('cpu 0x%x has no install name %s' % (cpu, old))
        done.append((cpu, sub, align, blob))
    write(dst, build(done))


def cmd_merge(shim, orig, dst, mode):
    shim_parts = slices(read(shim))
    orig_parts = slices(read(orig))
    out = list(shim_parts)
    have = {}
    for p in out:
        have[p[0]] = 1
    orig_i386 = [p for p in orig_parts if p[0] == CPU_I386]
    if mode != 'tiger':
        if have.get(CPU_I386) and not orig_i386:
            out = [p for p in out if p[0] != CPU_I386]
        elif not have.get(CPU_I386) and orig_i386:
            out.append(orig_i386[0])
            have[CPU_I386] = 1
    for p in orig_parts:
        if p[0] in (CPU_PPC, CPU_PPC64) and not have.get(p[0]):
            out.append(p)
            have[p[0]] = 1
    if not out:
        fail('nothing to write')
    write(dst, build(out))


def main(argv):
    if len(argv) == 6 and argv[1] == 'patch-id':
        cmd_patch_id(argv[2], argv[3], argv[4], argv[5])
    elif len(argv) == 6 and argv[1] == 'merge' and argv[5] in ('tiger', 'other'):
        cmd_merge(argv[2], argv[3], argv[4], argv[5])
    else:
        fail('usage: patch-id IN OUT OLD NEW | merge SHIM ORIG OUT tiger|other')


if __name__ == '__main__':
    main(sys.argv)
