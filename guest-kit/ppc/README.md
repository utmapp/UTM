# PowerPC Mac OS X guest kit (Tiger, Leopard)

VirtualIntelMac's guest agent and text clipboard helper
([VirtualIntelMacOnAppleSilicon](https://github.com/nfzerox/VirtualIntelMacOnAppleSilicon), MIT,
release 2.2), built for Mac OS X 10.4/10.5 PowerPC. The workflow `ppc-guest-tools.yml` builds
them; nothing is compiled on the Mac.

## How it is built

- Toolchain: the `ghcr.io/variantxyz/gcc-powerpc-apple-darwin8` image (GCC 14.2 with
  Objective-C, cctools-port, Mac OS X 10.4u SDK) on a Linux runner.
- `desugar-objc.py` rewrites the clang-only Objective-C syntax in VirtualIntelMac's sources
  (object literals, boxed expressions, `@autoreleasepool`, class dot syntax) into classic
  Objective-C that GCC accepts. `utm-ppc-prefix.h` and `utm-ppc-runtime.m` supply what that
  needs, plus the property accessors Tiger's runtime lacks.
- `vim-ppc.patch` moves the helpers from VMware SVGA and the PC COM ports to the PCI serial
  ports UTM adds (QEMU `pci-serial`, vendor 1b36:0002). On PowerPC the PCI properties are
  big-endian.

## How it connects

UTM gives Radeon 9700 (Mac OS X 10.3–10.5) VMs two PCI serial ports. Tiger and Leopard load
Apple16X50Serial for them and name them `/dev/cu.pci-serialNN`, where NN is the decimal PCI
slot:

| Slot | Device | Use |
|------|--------|-----|
| 0x1d | `/dev/cu.pci-serial29` | guest agent (QGA protocol), always present |
| 0x1e | `/dev/cu.pci-serial30` | clipboard, with *Sharing → Clipboard Sharing* on |

Apple's serial driver stops delivering data to an open port after the Mac has slept, so the agent
restarts itself on wake and opens its port again.

This works with any VM network mode. Mac OS X 10.2 (and earlier) has no PCI serial driver, so
the helpers can't run there. 10.3 is untested.

Tiger's Apple16X50Serial (1.6, the same file from 10.4.0 to 10.4.11) starts each port's work loop
twice: `IOWorkLoop::workLoop()` returns it ready and the driver calls `init()` on it again, which
gives the port two work loop threads. With two processors (a Power Mac G5 VM) one of them can end
itself by mistake and free the work loop in use, and the kernel panics within minutes. Leopard's
driver no longer has the second call. `update-16x50.py` takes it out of Tiger's: one instruction,
only in that exact file. The original is kept and `--uninstall` puts it back.

## Install

Mount `GuestTools.iso` and open **Install UTM Guest Tools** (*Customize* lists the components),
or open **Install.command** to install all of them from Terminal. Undo it with
`sudo sh Install.command --uninstall`.

On Leopard the clipboard component also turns automatic sleep off (`pmset -a sleep 0`), as the
Intel kit does; the Sleep menu item still works.

## Time zones

The kit also brings current time zone rules (for example Brazil without daylight saving time
since 2019), built by the Intel kit's `build-tz-data.sh`: the IANA files in
`/usr/share/zoneinfo` and the time zone item of ICU's data package, which the system formats the
time with, menu bar clock included (`update-icu-tz.py`; ICU 3.2's `icudt32b.dat` on Tiger,
ICU 3.6's `icudt36b.dat` on Leopard). The originals are kept and `--uninstall` puts them back.
