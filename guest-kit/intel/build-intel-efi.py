#!/usr/bin/env python3
"""Build ONE OpenCore disk for several Mac OS X Intel guests (Snow Leopard ... High Sierra).

Derived from VirtualIntelMac's Source/scripts/build-opengl-firmware.py (MIT,
https://github.com/nfzerox/VirtualIntelMacOnAppleSilicon), which builds one disk per guest.
Everything that differs between its per-guest disks is either a kext, which OpenCore loads
only for the kernel it names (MinKernel/MaxKernel), or a setting the other guests ignore:

  * each guest's VMsvga2, VMsvga2Accel (and its period VoodooHDA) go in EFI/OC/Kexts/Darwin<N>/,
    with that guest's IOHardwareModel and AccelCaps, loaded only on Darwin <N>;
  * each guest's native recovery dependencies are forced only on its own Darwin version;
  * boot-args are the union: slto_us (Snow Leopard's lock deadline), kext-dev-mode (Yosemite's
    kext signing) and amfi_get_out_of_my_way (El Capitan+) are ignored by kernels without them;
  * csr-active-config is ignored before El Capitan;
  * VIMSerialStartup (VirtualIntelMac) starts the two PC serial ports one after the other on
    Snow Leopard 10.6.7+ and Lion, which otherwise race and can lose /dev/cu.serial1, the
    clipboard's port;
  * RebuildAppleMemoryMap (needed by Snow Leopard) and Mavericks' cleared boot background apply
    to the whole disk; the rebuilt map takes SyncRuntimePermissions in place of
    EnableWriteUnprotector, or 10.9+ (which map EFI runtime memory by its attributes) panic
    with a kernel NX fault in AppleEFIRuntime.

Leopard needs a 32-bit kernel scheme and another SMBIOS model for the whole disk: it keeps its
own disk (VirtualIntelMac's script, --guest leopard). VirtualIntelMac's build-unified-efi.py
keeps one OpenCore root per OS and needs the host to name the OS (fw_cfg), which UTM does not
know; one root with per-kernel kexts boots whichever of these guests is installed.

usage: build-intel-efi.py --vim VIM_CHECKOUT --output DIR GUEST [GUEST ...]
"""
import argparse, hashlib, plistlib, runpy, sys, tarfile, tempfile
from pathlib import Path

KERNEL = {'snowleopard': 10, 'lion': 11, 'mountainlion': 12, 'mavericks': 13,
          'yosemite': 14, 'elcapitan': 15, 'sierra': 16, 'highsierra': 17}
SDK = {'snowleopard': '10.6', 'lion': '10.7', 'mountainlion': '10.8', 'mavericks': '10.9',
       'yosemite': '10.10', 'elcapitan': '10.11', 'sierra': '10.12', 'highsierra': '10.13'}
MODEL = {'snowleopard': 'Intel HD Graphics 3000', 'lion': 'Intel HD Graphics 3000',
         'mountainlion': 'Intel HD Graphics 4000', 'mavericks': 'Intel HD Graphics 4000',
         'yosemite': 'Intel Iris Pro', 'elcapitan': 'Intel Iris Pro',
         'sierra': 'Intel HD Graphics 630', 'highsierra': 'Intel HD Graphics 630'}
PERIOD = ('snowleopard', 'lion', 'mountainlion')
APPLE = '7C436110-AB2A-4BBB-A880-FE41995C9F82'


def add_boot_arg(config, arg):
    apple = config['NVRAM']['Add'][APPLE]
    key = arg.split('=')[0] + '='
    parts = [p for p in apple.get('boot-args', '').split() if not p.startswith(key)]
    apple['boot-args'] = ' '.join(parts + [arg])


def write_tree(fat, src, dest):
    for file in sorted(src.rglob('*')):
        if file.is_symlink():
            raise ValueError('Unexpected kernel payload symlink: ' + str(file))
        if file.is_file():
            path = dest + '/' + str(file.relative_to(src))
            parts = fat.parts(path)
            exists = fat.find(fat.directory(parts[:-1], create=True), parts[-1]) is not None
            fat.write(path, file.read_bytes(), replace=exists)


def main():
    ap = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    ap.add_argument('--vim', type=Path, required=True, help='VirtualIntelMac checkout (Source/ inside)')
    ap.add_argument('--output', type=Path, required=True, help='New output directory')
    ap.add_argument('guests', nargs='+', choices=sorted(KERNEL))
    args = ap.parse_args()
    if args.output.exists():
        ap.error('Use a new output directory')
    source = args.vim / 'Source'
    guests = sorted(set(args.guests), key=KERNEL.get)
    # VirtualIntelMac's scripts import their siblings (build_signing, firmware_source, ...).
    sys.path.insert(0, str(source / 'scripts'))

    archive = source / 'prebuilt/PassthroughOpenGL/common/firmware-inputs.tar.xz'
    with tarfile.open(archive) as package:
        entries = {}
        for item in package.getmembers():
            if not item.isfile() or item.name in entries or item.size > 16 * 1024 * 1024:
                raise ValueError('Invalid firmware input')
            entries[item.name] = package.extractfile(item).read()
    manifest = plistlib.loads(entries.pop('Manifest.plist'))
    if manifest.get('Files') != {n: hashlib.sha256(d).hexdigest() for n, d in entries.items()}:
        raise ValueError('Legacy firmware manifest mismatch')
    FAT32 = runpy.run_path(str(source / 'scripts/efi-fat32.py'))['FAT32']
    with tarfile.open(source / 'vendor/app-firmware-inputs.tar.gz') as base:
        data = bytearray(base.extractfile('mojave/BOOT.img').read())
        variables = base.extractfile('VARS.fd').read()
    fat = FAT32(data)
    for name, content in sorted(entries.items()):
        parts = fat.parts(name)
        existing = fat.find(fat.directory(parts[:-1], create=True), parts[-1])
        fat.write(name, content, replace=existing is not None)

    config = plistlib.loads(fat.read('EFI/OC/config.plist'))
    # Penryn Xeon processor type (metadata only), as VirtualIntelMac sets for every guest.
    config['PlatformInfo']['Generic']['ProcessorType'] = 0x0402
    if 'mavericks' in guests:
        # Mavericks' boot.efi reads DefaultBackgroundColor as "black mode" (no logo, no
        # spinner); without it every guest shows Apple's normal boot screen.
        guid = '4D1EDE05-38C7-4A6A-9CC6-4BCCA8B38C14'
        config['NVRAM']['Add'].get(guid, {}).pop('DefaultBackgroundColor', None)
        deleted = config['NVRAM'].setdefault('Delete', {}).setdefault(guid, [])
        if 'DefaultBackgroundColor' not in deleted:
            deleted.append('DefaultBackgroundColor')
    if 'snowleopard' in guests:
        # Darwin 10's below-first_avail coalescing and its 250 ms TLB/lock deadline.
        config['Booter']['Quirks']['RebuildAppleMemoryMap'] = True
        # OpenCore's pairing for a rebuilt map on firmware with a memory attributes table
        # (UTM's edk2): without it EFI runtime code is mapped non-executable, and Mavericks
        # and later panic (kernel NX fault) on their first runtime call (AppleEFINVRAM).
        config['Booter']['Quirks']['SyncRuntimePermissions'] = True
        config['Booter']['Quirks']['EnableWriteUnprotector'] = False
        add_boot_arg(config, 'slto_us=1000000')
    if 'yosemite' in guests:
        add_boot_arg(config, 'kext-dev-mode=1')
    if any(KERNEL[g] >= 15 for g in guests):
        config['NVRAM']['Add'][APPLE]['csr-active-config'] = (0x67).to_bytes(4, 'little')
        add_boot_arg(config, 'amfi_get_out_of_my_way=0x1')

    loader = source / 'prebuilt/PassthroughOpenGL/Firmware/OpenCore'
    loader_receipt = runpy.run_path(str(source / 'scripts/build-opengl-opencore.py'))['verify'](loader)
    fat.write('EFI/OC/OpenCore.efi', (loader / 'OpenCore.efi').read_bytes(), replace=True)
    fat.write('EFI/OC/Drivers/OpenHfsPlus.efi', (loader / 'OpenHfsPlus.efi').read_bytes(), replace=True)

    # Per-guest kexts. The base disk's own VMsvga2/VMsvga2Accel entries are replaced by one
    # pair per guest; its VoodooHDA stays for the guests without a period build (Mavericks).
    add = config['Kernel']['Add']
    first = next(i for i, e in enumerate(add) if e['BundlePath'] in ('VMsvga2.kext', 'VMsvga2Accel.kext'))
    template = {e['BundlePath']: dict(e) for e in add if e['BundlePath'] in ('VMsvga2.kext', 'VMsvga2Accel.kext')}
    add[:] = [e for e in add if e['BundlePath'] not in template]
    voodoo = [e for e in add if e['BundlePath'] == 'VoodooHDA.kext']
    native_audio = [g for g in guests if g in PERIOD or KERNEL[g] >= 14]
    stock_audio = [KERNEL[g] for g in guests if g not in native_audio]
    for e in voodoo:
        if stock_audio:
            e.update(MinKernel=f'{min(stock_audio)}.0.0', MaxKernel=f'{max(stock_audio)}.99.99')
        else:
            e['Enabled'] = False
    pairs, audio = [], []
    for g in guests:
        k, folder = KERNEL[g], f'Darwin{KERNEL[g]}'
        for family, names in (('Kernel', ('VMsvga2', 'VMsvga2Accel')), ('Audio', ('VoodooHDA',))):
            if family == 'Audio' and g not in native_audio:
                continue
            src = source / 'prebuilt/PassthroughOpenGL' / g / family
            receipt = plistlib.loads((src / 'BuildReceipt.plist').read_bytes())
            if (receipt.get('FormatVersion') != 1 or receipt.get('SDKVersion') != SDK[g] or
                    receipt.get('AudioOnly') != (family == 'Audio')):
                raise ValueError(g + ' ' + family + ' targets the wrong guest ABI')
            for n in names:
                if not (src / (n + '.kext/Contents/MacOS/' + n)).is_file():
                    raise ValueError('Missing guest kernel driver: ' + g + ' ' + n)
                write_tree(fat, src / (n + '.kext'), f'EFI/OC/Kexts/{folder}/{n}.kext')
        path = f'EFI/OC/Kexts/{folder}/VMsvga2.kext/Contents/Info.plist'
        info = plistlib.loads(fat.read(path))
        info['IOKitPersonalities']['VMsvga2']['IOHardwareModel'] = MODEL[g]
        fat.write(path, plistlib.dumps(info), replace=True)
        path = f'EFI/OC/Kexts/{folder}/VMsvga2Accel.kext/Contents/Info.plist'
        info = plistlib.loads(fat.read(path))
        info['IOKitPersonalities']['VMsvga2Accel'].update(
            AccelCaps=15 if g in PERIOD else 5, VIMDirectGLCompositor=True, VIMDirectGLGPUPresentation=True)
        fat.write(path, plistlib.dumps(info), replace=True)
        for name in ('VMsvga2.kext', 'VMsvga2Accel.kext'):
            e = dict(template[name])
            e.update(BundlePath=f'{folder}/{name}', Arch='x86_64', MinKernel=f'{k}.0.0',
                     MaxKernel=f'{k}.99.99', Enabled=True,
                     Comment=f'Virtual Intel Mac {g} PassthroughOpenGL surfaces')
            pairs.append(e)
        if g in native_audio:
            e = dict(voodoo[0]) if voodoo else dict(BundlePath='', ExecutablePath='Contents/MacOS/VoodooHDA',
                                                       PlistPath='Contents/Info.plist', MaxKernel='', MinKernel='',
                                                       Comment='', Enabled=True, Arch='Any')
            e.update(BundlePath=f'{folder}/VoodooHDA.kext', Arch='x86_64', MinKernel=f'{k}.0.0',
                     MaxKernel=f'{k}.99.99', Enabled=True, Comment=f'{g} period VoodooHDA')
            audio.append(e)
    add[first:first] = pairs
    at = max((i for i, e in enumerate(add) if e['BundlePath'] == 'VoodooHDA.kext'), default=len(add) - 1) + 1
    add[at:at] = audio

    # Native recovery dependencies, each on its own Darwin version.
    native = [('com.apple.iokit.IOGraphicsFamily', 'IOGraphicsFamily.kext', 'IOGraphicsFamily', 'Info.plist'),
              ('com.apple.iokit.IOSerialFamily', 'IOSerialFamily.kext', 'Contents/MacOS/IOSerialFamily', 'Contents/Info.plist'),
              ('com.apple.driver.Apple16X50Serial', 'Apple16X50Serial.kext', 'Contents/MacOS/Apple16X50Serial', 'Contents/Info.plist'),
              ('com.apple.driver.Apple16X50ACPI', 'Apple16X50Serial.kext/Contents/PlugIns/Apple16X50ACPI.kext', 'Contents/MacOS/Apple16X50ACPI', 'Contents/Info.plist'),
              ('com.apple.kext.OSvKernDSPLib', 'OSvKernDSPLib.kext', 'Contents/MacOS/OSvKernDSPLib', 'Contents/Info.plist'),
              ('com.apple.iokit.IOAudioFamily', 'IOAudioFamily.kext', 'Contents/MacOS/IOAudioFamily', 'Contents/Info.plist')]
    force = config['Kernel'].setdefault('Force', [])
    ids = {n[0] for n in native} | {'com.apple.kec.Libm', 'com.apple.vecLib.kext'}
    force[:] = [e for e in force if e['Identifier'] not in ids]
    for g in guests:
        k = KERNEL[g]
        chain = list(native)
        if k >= 15:
            chain[-1:-1] = [('com.apple.kec.Libm', 'Libm.kext', 'Contents/MacOS/Libm', 'Contents/Info.plist'),
                            ('com.apple.vecLib.kext', 'vecLib.kext', 'Contents/MacOS/vecLib', 'Contents/Info.plist')]
        for identifier, bundle, executable, info in chain:
            force.append(dict(Arch='x86_64', BundlePath='System/Library/Extensions/' + bundle,
                              Comment='Native OS X recovery dependency', Enabled=True, ExecutablePath=executable,
                              Identifier=identifier, MaxKernel=f'{k}.99.99', MinKernel=f'{k}.0.0', PlistPath=info))

    if 'lion' in guests:
        # VirtualIntelMac's Lion 11G63 name-cache fix (build-unified-efi.py), a kernel patch
        # limited to Darwin 11.4.2.
        lion_fix = runpy.run_path(str(source / 'scripts/build-unified-efi.py'))['lion_namecache_config']
        config = plistlib.loads(lion_fix(plistlib.dumps(config, sort_keys=False)))
        add = config['Kernel']['Add']

    serial = [g for g in ('snowleopard', 'lion') if g in guests]
    if serial:
        # The same kext serves both kernels (identical IOSerialBSDClient ABI, as VirtualIntelMac
        # uses it): one entry from the first guest's MinKernel to the last one's MaxKernel.
        entries = runpy.run_path(str(source / 'scripts/build-snowleopard-serial-efi.py'))['serial_profile_entries']
        executable = (source / 'prebuilt/firmware/VIMSerialStartup').read_bytes()
        profiles = [entries(plistlib.dumps(config, sort_keys=False), executable, g) for g in serial]
        config = plistlib.loads(profiles[0].pop('config.plist'))
        add = config['Kernel']['Add']
        last = plistlib.loads(profiles[-1]['config.plist'])['Kernel']['Add'][-1] if len(profiles) > 1 else add[-1]
        add[-1].update(MaxKernel=last['MaxKernel'], Comment='Serialize native PC UART publication')
        for path, content in profiles[0].items():
            fat.write('EFI/OC/' + path, content, replace=False)

    # QEMU's isa-applesmc answers in time; VirtualSMC's replies time out under emulation
    # (grey screen at login on Snow Leopard). Same as the per-guest kits.
    for e in add:
        if e['BundlePath'] == 'VirtualSMC.kext':
            e['Enabled'] = False

    fat.write('EFI/OC/config.plist', plistlib.dumps(config, sort_keys=False), replace=True)
    args.output.mkdir(parents=True)
    with tempfile.TemporaryDirectory(prefix='utm-intel-efi-') as scratch:
        boot = Path(scratch) / 'BOOT.img'
        boot.write_bytes(data)
        runpy.run_path(str(source / 'scripts/make-efi-disk.py'))['create'](boot, args.output / 'EFI.img', quiet=True)
    (args.output / 'VARS.fd').write_bytes(variables)
    (args.output / 'CODE.fd').write_bytes((source / 'prebuilt/firmware/OVMF_CODE.fd').read_bytes())
    receipt = {'FormatVersion': 1, 'Guests': guests, 'Quiet': True,
               'SourceArchiveSHA256': hashlib.sha256(archive.read_bytes()).hexdigest(),
               'Files': {n: hashlib.sha256((args.output / n).read_bytes()).hexdigest()
                         for n in ('EFI.img', 'VARS.fd', 'CODE.fd')}}
    if loader_receipt is not None:
        receipt['OpenCoreBuild'] = loader_receipt
    (args.output / 'BuildReceipt.plist').write_bytes(plistlib.dumps(receipt))
    print(args.output)


if __name__ == '__main__':
    main()
