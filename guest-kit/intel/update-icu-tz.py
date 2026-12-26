#!/usr/bin/python
# update-icu-tz.py KIT STATE [--uninstall]
# Foundation (the menu bar clock, every app) takes time zone offsets from ICU's data
# package /usr/share/icu/icudt<version>l.dat, not from /usr/share/zoneinfo, so new
# time zone files alone leave the old rules (Brazil's daylight saving time) on screen.
# Replace the time zone items of that package with current ones from the kit:
#   ICU 3.2 (10.4), 3.6 (10.5), 4.0 (10.6): KIT/ICU/40/zoneinfo.res (the ICU 3.2-4.2
#                          layout; the big-endian packages of PowerPC: KIT/ICU/40b)
#   ICU 4.4 and later:     KIT/ICU/44/*.res (zoneinfo64, metaZones, timezoneTypes,
#                          windowsZones; only the items the package has)
# The original package is kept once in STATE/icu-original for --uninstall.
# Python 2.3 or later (Mac OS X 10.4).
import os, re, shutil, struct, sys

ICU = '/usr/share/icu'


def read_package(data, e):
    """ICU common data (CmnD): header, TOC of (name offset, data offset), names, items.
    e: '<' little-endian (icudt*l), '>' big-endian (icudt*b)."""
    hsize = struct.unpack(e + 'H', data[0:2])[0]
    if data[2:4] != '\xda\x27' or data[12:16] != 'CmnD' or ord(data[8]) != (e == '>'):
        raise ValueError('not an ICU common data package of the expected byte order')
    count = struct.unpack(e + 'I', data[hsize:hsize + 4])[0]
    toc = [struct.unpack(e + 'II', data[hsize + 4 + 8 * i:hsize + 12 + 8 * i]) for i in range(count)]
    starts = [d for n, d in toc] + [len(data) - hsize]
    starts.sort()
    items = []
    for n, d in toc:
        name = data[hsize + n:data.index('\0', hsize + n)]
        end = starts[starts.index(d) + 1]
        items.append((name, data[hsize + d:hsize + end]))
    return data[:hsize], items


def write_package(header, items, e):
    count = len(items)
    names = ''
    noffs = []
    base = 4 + 8 * count
    for name, _ in items:
        noffs.append(base + len(names))
        names += name + '\0'
    pos = base + len(names)
    pos += -pos % 16
    body = ''
    doffs = []
    for _, item in items:
        doffs.append(pos + len(body))
        body += item + '\xaa' * (-len(item) % 16)
    toc = struct.pack(e + 'I', count) + ''.join([struct.pack(e + 'II', noffs[i], doffs[i]) for i in range(count)])
    pad = '\xaa' * (pos - base - len(names))  # ICU's pkgdata pads with 0xaa
    return header + toc + names + pad + body


def main():
    kit, state = sys.argv[1], sys.argv[2]
    orig = os.path.join(state, 'icu-original')
    packages = [f for f in os.listdir(ICU) if re.match(r'^icudt\d+[lb]\.dat$', f)]
    if sys.argv[3:] == ['--uninstall']:
        if not os.path.isdir(orig):
            return 0
        for f in os.listdir(orig):
            shutil.copy2(os.path.join(orig, f), os.path.join(ICU, f + '.kit-new'))
            os.rename(os.path.join(ICU, f + '.kit-new'), os.path.join(ICU, f))
        shutil.rmtree(orig)
        print 'Original ICU time zone data restored.'
        return 0
    for f in packages:
        m = re.match(r'^icudt(\d+)([lb])', f)
        version, big = int(m.group(1)), m.group(2) == 'b'
        e = big and '>' or '<'
        if version in (32, 36, 40):
            src = os.path.join(kit, 'ICU', big and '40b' or '40')
        elif version >= 44 and not big:
            src = os.path.join(kit, 'ICU', '44')
        else:
            print 'ICU %d (%s): no time zone data in this kit for it; left unchanged.' % (version, f)
            continue
        path = os.path.join(ICU, f)
        if not os.path.exists(os.path.join(orig, f)):
            if not os.path.isdir(orig):
                os.makedirs(orig)
            shutil.copy2(path, os.path.join(orig, f))
        data = open(os.path.join(orig, f), 'rb').read()
        header, items = read_package(data, e)
        prefix = f[:-len('.dat')] + '/'
        changed = []
        for i in range(len(items)):
            name = items[i][0]
            res = os.path.join(src, name[len(prefix):])
            if name.startswith(prefix) and os.path.isfile(res):
                items[i] = (name, open(res, 'rb').read())
                changed.append(name[len(prefix):])
        if not changed:
            print '%s: no time zone items found; left unchanged.' % f
            continue
        tmp = path + '.kit-new'
        out = open(tmp, 'wb')
        out.write(write_package(header, items, e))
        out.close()
        os.chmod(tmp, 0644)
        os.rename(tmp, path)
        print 'ICU time zone data updated in %s (%s).' % (f, ', '.join(changed))
    return 0


if __name__ == '__main__':
    sys.exit(main())
