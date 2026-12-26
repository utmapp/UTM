/* SPDX-License-Identifier: GPL-2.0-or-later */
#ifndef PT_AGENT_H
#define PT_AGENT_H
#include <stdint.h>
#define PTA_INSN 0x00005041u
#define PTA_MAGIC 0x50544147u
#define PTA_MAX_ARGS 64u
#define PTA_MAX_REQUEST 65536u
#define PTA_MAX_OUTPUT (1024u * 1024u)
/* Protocol 3 confirms capabilities. Protocol 2 file envelopes stay compatible.
 * Protocol 2 adds host -> guest file transfers. HELLO carries the guest's version in r5 and returns the
 * host's; a version-1 guest (r5 = 0) keeps working for commands and is told it cannot receive files. */
#define PTA_VERSION 3u
#define PTA_TRANSFER_VERSION 2u
#define PTA_CHUNK 65536u /* XCHUNK: the guest's buffer is always this large */
#define PTA_NAME_MAX 255u
#define PTA_XHEAD \
    (8u + 32u + 4u + 4u + PTA_NAME_MAX) /* XBEGIN header: size BE64, sha256, kind BE32, name length BE32, name */
enum {
    PTA_XFILE,
    PTA_XCLIPBOARD,
    PTA_XFORKS
}; /* kind: publish into ~/Desktop, or set the Tiger pasteboard (UTF-8 text), or a Mac file with its forks */
/* PTA_XFORKS, for a guest that said PTA_CAP_FORKS: a file with what its data fork alone would lose. The stream is
 * PTA_FORKS_HEAD bytes - the Finder information (FInfo and FXInfo, as com.apple.FinderInfo holds them) and the
 * resource fork's length BE32 - then the resource fork, then the data fork. Published as PTA_XFILE is. The host
 * clears what belongs to the folder or the system the file came from (pt_forks.h). The way back: such a guest, when
 * it has PTA_CAP_EXPORT too, is asked for a file with "/Ptolemy/files PATH forks" and sends the same stream. */
#define PTA_FORKS_HEAD 36u
#define PTA_CLIP_MAX (1024u * 1024u)
#define PTA_XLIMIT 0xffff0000u /* offsets are 32-bit */
#define PTA_PATH_MAX 1024u /* XDONE: published path, NUL-terminated in a buffer this large */
enum {
    PTA_OK,
    PTA_AGAIN,
    PTA_BUSY,
    PTA_INVALID,
    PTA_FAULT,
    PTA_DENIED,
    PTA_CANCELLED
};
enum {
    PTA_HELLO,
    PTA_POLL,
    PTA_OUTPUT,
    PTA_FINISH,
    PTA_CHECK,
    PTA_BYE,
    PTA_XBEGIN,
    PTA_XCHUNK,
    PTA_XCOMMIT,
    PTA_XDONE,
    PTA_OPTICS,
    PTA_INPUT,
    PTA_POINTER,
    PTA_EXPORT_BEGIN,
    PTA_EXPORT_CHUNK,
    PTA_EXPORT_COMMIT
};
/* Video (pt_video.h): for any process of the guest, without the agent's token, and with no agent at all.
 * r4 session, r5 frame, r6 address, r7 length unless noted; results in r3 and, where noted, r4 and r5.
 * PROBE: -> r4 PTV_VERSION, r5 1 when a decoder is there, r6 PTA_PROBE_TOOLS | 1 when there is an agent. OPEN: r5 width << 16 | height, r6/r7 the avcC -> r4 session.
 * DECODE: r6/r7 the compressed frame (up to PTV_MAX_FRAME). FETCH: r6 the 2vuy buffer, r7 its bytes per row.
 * DROP: r5 a frame or PTV_ALL. CLOSE. */
enum {
    PTA_VIDEO_PROBE = 32,
    PTA_VIDEO_OPEN,
    PTA_VIDEO_DECODE,
    PTA_VIDEO_FETCH,
    PTA_VIDEO_DROP,
    PTA_VIDEO_CLOSE
};
/* PROBE's r6. Every engine answers PROBE, so Ptolemy Tools Classic learns from it what else it may call: an engine of
 * before leaves r6 as it was, and a call an engine does not know is an illegal instruction in the guest. The mark
 * says the engine knows PTA_CLASSIC_HOST; bit 0, that it has an agent, so HELLO and the rest are answered. */
#define PTA_PROBE_TOOLS 0x50544300u
/* PROBE's r7 (left as the caller had it by an engine of before, which r6 must not show: an older extension compares
 * r6): this engine takes PTA_CLASSIC_POINTER. */
#define PTA_PROBE_POINTER 0x50544350u
#define PTA_CAP_INPUT 1u
#define PTA_CAP_EXPORT 2u
#define PTA_CAP_POINTER 4u
#define PTA_CAP_FORKS 8u
#define PTA_INPUT_ABI 1u
typedef struct PtAgent PtAgent;
typedef struct {
    uint64_t at;
    int32_t x, y;
    uint32_t width, height, state;
} PtGuestPointer;
int pt_agent_pointer(PtAgent *, uint32_t token, const uint8_t wire[24]);
int pt_agent_pointer_read(PtAgent *, PtGuestPointer *);
unsigned pt_agent_capabilities(PtAgent *, uint32_t *session);
/* Explicit development mode only. Parent directory must be owned and 0700.
 * Socket is 0600; same-host-user access, not a boundary against that user. */
PtAgent *pt_agent_open(const char *socket_path);
void pt_agent_close(PtAgent *);
int pt_agent_register_caps(PtAgent *, uint32_t version, uint32_t caps, uint32_t *token);
int pt_agent_register(PtAgent *, uint32_t guest_version, uint32_t *token);
/* pull consumes a job only after the adapter validated the entire destination. */
int pt_agent_pull(PtAgent *, uint32_t token, void *, uint32_t capacity, uint32_t *id, uint32_t *n,
                  uint32_t *timeout_ms);
int pt_agent_output(PtAgent *, uint32_t token, uint32_t id, const void *, uint32_t n);
int pt_agent_finish(PtAgent *, uint32_t token, uint32_t id, uint32_t exit_status);
int pt_agent_check(PtAgent *, uint32_t token, uint32_t id, uint32_t *cancel);
int pt_agent_export_begin(PtAgent *, uint32_t token, uint32_t job, uint64_t size);
int pt_agent_export_chunk(PtAgent *, uint32_t token, uint32_t job, uint64_t off, const void *, unsigned);
int pt_agent_export_commit(PtAgent *, uint32_t token, uint32_t job, const uint8_t sha[32]);
int pt_agent_input(PtAgent *, uint32_t token, unsigned state);
int pt_agent_unregister(PtAgent *, uint32_t token);
/* One transfer at a time (socket op 2). The guest pulls the stream in order: a chunk at the served end advances it
 * and the host's SHA-256; a chunk wholly inside the served part is re-read without side effects; a gap or a chunk
 * across the end is refused. COMMIT checks size and both hashes and may be repeated; only after it the guest
 * publishes and reports the path (or a failure) with DONE. A cancelled transfer answers PTA_CANCELLED. */
int pt_agent_xbegin(PtAgent *, uint32_t token, uint8_t head[PTA_XHEAD], uint32_t *id);
int pt_agent_xchunk(PtAgent *, uint32_t token, uint32_t id, uint32_t offset, uint8_t out[PTA_CHUNK], uint32_t *n);
int pt_agent_xcommit(PtAgent *, uint32_t token, uint32_t id, const uint8_t sha256[32]);
int pt_agent_xdone(PtAgent *, uint32_t token, uint32_t id, uint32_t status, const char *path);
int pt_agent_xprogress(PtAgent *, uint64_t *done,
                       uint64_t *size); /* 1 while a file transfer is active: bytes taken by the guest of size */
/* Read-only Optics diagnostics ABI, independent of agent transfer protocol 2. */
int pt_agent_optics_publish(PtAgent *, const void *, uint32_t);
int pt_agent_optics_status(PtAgent *, uint32_t token, void *);
struct CPU;
int pt_agent_hypercall(struct CPU *, uint32_t instruction, PtAgent *);
/* Ptolemy Tools Classic, the Mac OS 9 extension (guest/tools-classic): the same instruction and r0, no agent and no
 * token. PULSE: r4 its count, once a second. TEXT: r4 0 a DebugStr, 1 a note of the extension; r5, r6 the characters
 * (Mac Roman, up to 255). ERROR: r4 the system error. HOST: -> r4 the host's clock as Mac OS keeps it (seconds since
 * 1904, local time). Answers 1 with a line for the host's log (empty: nothing to say), 0 when the call is not one of
 * these. The extension's agent (guest/tools-classic/agent.c) makes the agent's calls above as well.
 * POINTER (only after PROBE's r7 said PTA_PROBE_POINTER; the engine answers it itself, pt_devices_classic_target):
 * -> r4 h, r5 v, where the Mac's pointer is in Mac OS 9's global pixels, for the extension's own cursor device to
 * move the cursor there; PTA_AGAIN while there is nowhere to go. */
enum {
    PTA_CLASSIC_PULSE = 64,
    PTA_CLASSIC_TEXT,
    PTA_CLASSIC_ERROR,
    PTA_CLASSIC_HOST,
    PTA_CLASSIC_POINTER
};
#define PTA_CLASSIC_LINE 320
int pt_classic_hypercall(struct CPU *, uint32_t instruction, char line[PTA_CLASSIC_LINE]);
#endif
