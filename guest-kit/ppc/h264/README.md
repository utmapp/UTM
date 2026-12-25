# Ptolemy Video (H.264 on the host)

QuickTime 7 `imdc`/`avc1` decompressor for Mac OS X 10.4/10.5 PowerPC. It decodes nothing
itself: each compressed frame goes to QEMU (`-M mac99,host-video=on`, `target/ppc/host-video.c`),
which decodes it with VideoToolbox and writes the 2vuy picture back. Where the host does not
answer, the component does not register and Apple's decoder plays as before.

From [Ptolemy](https://github.com/dadanobel/ptolemy) commit
`38e560745a2ce1b018126b69d7e5e92f53a5f8ac` (GPL-2.0-or-later), unchanged:
`guest/video/component.c`, `make-rsrc.py`, `Info.plist`, `guest/agent/call.S`,
`include/pt_agent.h`, `include/pt_video.h`. Built by `../build-ppc-tools.sh` in CI.

Log: `touch /tmp/ptvideo.log` in the guest, play a movie, read the file; remove it to stop.

Perian: QuickTime asks Perian's H.264 decoder before this one. Install.command turns on Perian's
own `PreferAppleCodecs` setting (domain `org.perian.Perian`, for the installing user), which makes
Perian decline H.264 and MPEG-4; `--uninstall` puts the previous value back. Apple's decoder stays
installed and plays whatever the host does not take.
