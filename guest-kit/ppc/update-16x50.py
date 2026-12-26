#!/usr/bin/python
# update-16x50.py STATE [--uninstall]
# Mac OS X 10.4's PCI serial driver (Apple16X50Serial 1.6, the same file from 10.4.0 to
# 10.4.11) starts each port's IOWorkLoop twice: IOWorkLoop::workLoop() returns it ready, and
# com_apple_driver_16X50BusInterface::start() calls init() on it again. The port then has two
# work loop threads. On a Mac with two processors one of them can clear workToDo between the
# other's two reads of it; that thread takes it for the order to end and frees the work loop
# in use, and the next serial interrupt panics the kernel. Mac OS X 10.5's driver no longer
# has the second call. Do the same here: that one call becomes "it worked" (li r3,1).
# The original is kept in STATE/16x50-original for --uninstall. Python 2.3 or later.
import md5, os, sys

EXT = '/System/Library/Extensions'
DRIVER = EXT + '/Apple16X50Serial.kext/Contents/MacOS/Apple16X50Serial'
ORIGINAL = 'be568f7602cc58d5b962490c901861d1'
OFFSET = 0x524c
CALL, OK = '\x4e\x80\x04\x21', '\x38\x60\x00\x01'     # bctrl; li r3,1


def read(path):
    f = open(path, 'rb')
    data = f.read()
    f.close()
    return data


def write(path, data):
    f = open(path, 'wb')
    f.write(data)
    f.close()


def replace(data):
    new = DRIVER + '.kit-new'
    write(new, data)
    os.chown(new, 0, 0)
    os.chmod(new, 0644)
    if read(new) != data:
        os.remove(new)
        raise IOError('could not write ' + new)
    os.rename(new, DRIVER)
    os.utime(EXT, None)     # the kernel and driver caches are made again at the next start


def main():
    saved = os.path.join(sys.argv[1], '16x50-original')
    data = read(DRIVER)
    if sys.argv[2:] == ['--uninstall']:
        if os.path.exists(saved):
            old = read(saved)
            if md5.new(old).hexdigest() == ORIGINAL and data == patched(old):
                replace(old)
                print 'Original PCI serial driver restored.'
            os.remove(saved)
        return 0
    if md5.new(data).hexdigest() != ORIGINAL:
        if data[OFFSET:OFFSET + 4] == OK:
            print 'PCI serial driver: already fixed.'
        else:
            print 'PCI serial driver: not the version of Mac OS X 10.4, left alone.'
        return 0
    write(saved, data)
    replace(patched(data))
    print 'PCI serial driver fixed (kernel panic with two processors).'
    return 0


def patched(data):
    assert data[OFFSET:OFFSET + 4] == CALL
    return data[:OFFSET] + OK + data[OFFSET + 4:]


sys.exit(main())
