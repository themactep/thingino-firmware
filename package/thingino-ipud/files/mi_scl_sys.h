/* mi_scl_sys.h - the scaler output port and the system library's frame-fetch
 * calls, as ipud's IPU frame feed uses them (libmi_scl.so, libmi_sys.so).
 *
 * SPDX-License-Identifier: MIT
 * Copyright (c) 2026 the thingino SigmaStar port contributors
 *
 * Types and function-pointer types only: ipud resolves the exports with
 * dlsym. The layouts are the ones ipud runs with on the 1230 release's
 * libraries (ARM EABI, 32-bit); the asserts at the end pin them.
 *
 * The libmi_sys.so frame calls were measured on the 1230 library with no
 * header to go by:
 *   - GetBuf takes no SoC id. It is one ioctl (0xc2086913) with a 520-byte
 *     payload: the port in bytes 0-15, the 488-byte buffer info in bytes
 *     16-503 (copied out to the caller), and the handle at 504.
 *   - PutBuf is ioctl 0x40046914 with the handle.
 *   - GetFd takes no SoC id.
 */
#ifndef MI_SCL_SYS_H
#define MI_SCL_SYS_H

#include <stddef.h>

#define MI_MOD_SCL      34      /* the scaler's module id (the ISP is 33) */
#define MI_PIXFMT_NV12  11      /* YUV 4:2:0 semi-planar */
#define MI_COMPR_NONE   0       /* no frame compression */
#define MI_BUFINFO_SIZE 488     /* the system library's buffer-info record */

/* A channel-port address. 16 bytes. */
typedef struct {
    unsigned int module;
    unsigned int device;
    unsigned int channel;
    unsigned int port;
} MI_ChnPort;

/* A scaler output port's parameters. 24 bytes. */
typedef struct {
    unsigned short x;           /* crop; x, y, width, height all 0 = whole input */
    unsigned short y;
    unsigned short width;
    unsigned short height;
    unsigned short out_w;       /* output size */
    unsigned short out_h;
    char mirror;
    char flip;
    unsigned char pad[2];       /* pixfmt starts 4-aligned */
    unsigned int pixfmt;        /* MI_PIXFMT_* */
    unsigned int compress;      /* MI_COMPR_* */
} MI_SclPortAttr;

/* The buffer-info record GetBuf fills, kept opaque: ipud reads the frame
 * fields at offsets of its own. */
typedef struct {
    unsigned char raw[MI_BUFINFO_SIZE];
} MI_BufInfo;

/* The exports; all return int, 0 on success. */
typedef int (*fn_MI_SCL_SetOutputPortParam)(unsigned int dev, unsigned int chn,
                                            unsigned int port, MI_SclPortAttr *attr);
typedef int (*fn_MI_SCL_GetOutputPortParam)(unsigned int dev, unsigned int chn,
                                            unsigned int port, MI_SclPortAttr *attr);
/* Port enable and disable. */
typedef int (*fn_MI_SCL_PortOp)(unsigned int dev, unsigned int chn, unsigned int port);
typedef int (*fn_MI_SYS_GetBuf)(MI_ChnPort *cp, MI_BufInfo *info, int *handle);
typedef int (*fn_MI_SYS_PutBuf)(int handle);
typedef int (*fn_MI_SYS_GetFd)(MI_ChnPort *cp, int *fd);
typedef int (*fn_MI_SYS_CloseFd)(int fd);
typedef int (*fn_MI_SYS_SetDepth)(unsigned short soc, MI_ChnPort *cp,
                                  unsigned int user_depth, unsigned int buf_depth);

/* The layouts. */
_Static_assert(sizeof(MI_ChnPort) == 16, "MI_ChnPort size");
_Static_assert(offsetof(MI_ChnPort, module) == 0, "ChnPort.module");
_Static_assert(offsetof(MI_ChnPort, device) == 4, "ChnPort.device");
_Static_assert(offsetof(MI_ChnPort, channel) == 8, "ChnPort.channel");
_Static_assert(offsetof(MI_ChnPort, port) == 12, "ChnPort.port");

_Static_assert(sizeof(MI_SclPortAttr) == 24, "MI_SclPortAttr size");
_Static_assert(offsetof(MI_SclPortAttr, x) == 0, "SclPortAttr.x");
_Static_assert(offsetof(MI_SclPortAttr, y) == 2, "SclPortAttr.y");
_Static_assert(offsetof(MI_SclPortAttr, width) == 4, "SclPortAttr.width");
_Static_assert(offsetof(MI_SclPortAttr, height) == 6, "SclPortAttr.height");
_Static_assert(offsetof(MI_SclPortAttr, out_w) == 8, "SclPortAttr.out_w");
_Static_assert(offsetof(MI_SclPortAttr, out_h) == 10, "SclPortAttr.out_h");
_Static_assert(offsetof(MI_SclPortAttr, mirror) == 12, "SclPortAttr.mirror");
_Static_assert(offsetof(MI_SclPortAttr, flip) == 13, "SclPortAttr.flip");
_Static_assert(offsetof(MI_SclPortAttr, pixfmt) == 16, "SclPortAttr.pixfmt");
_Static_assert(offsetof(MI_SclPortAttr, compress) == 20, "SclPortAttr.compress");

_Static_assert(sizeof(MI_BufInfo) == MI_BUFINFO_SIZE, "MI_BufInfo size");
_Static_assert(offsetof(MI_BufInfo, raw) == 0, "BufInfo.raw");

#endif /* MI_SCL_SYS_H */
