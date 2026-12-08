/* mi_scl_sys.h - the MI_SCL output-port and MI_SYS frame-fetch ABI on Infinity6C
 * (drop 1230), as the IPU frame feed uses it.
 *
 * Port, bind and enum layouts follow raptor-hal's vendored i6c headers
 * (sigmastar-headers/infinity6c, from OpenIPC divinus, MIT). The frame-fetch
 * calls were read off the shipped 1230 libmi_sys.so (2026-11-10, objdump -M
 * force-thumb), because no header carries them for MI 3:
 *
 *   MI_SYS_ChnOutputPortGetBuf(port*, bufinfo*, handle*)   no SoC id; ioctl
 *       0xc2086913, a 520-byte payload: port 0..15, BufInfo 16..503 (488 B,
 *       memcpy'd out), handle at 504.
 *   MI_SYS_ChnOutputPortPutBuf(handle)                     ioctl 0x40046914
 *   MI_SYS_GetFd(port*, int *fd)                           no SoC id
 *   MI_SYS_SetChnOutputPortDepth(u16 soc, port*, user, buf)
 *
 * MI_SYS_BufInfo_t is kept opaque (488 bytes); the frame fields are read at the
 * offsets in scl_src.c, which were located on hardware (README.md).
 */
#ifndef MI_SCL_SYS_H
#define MI_SCL_SYS_H

#define MI_MOD_SCL          34      /* i6c_sys_mod: ISP 33, SCL 34 */
#define MI_PIXFMT_NV12      11      /* I6C_PIXFMT_YUV420SP */
#define MI_COMPR_NONE       0
#define MI_BUFINFO_SIZE     488

typedef struct { unsigned int module, device, channel, port; } MI_ChnPort;

typedef struct {
    unsigned short x, y, width, height;   /* crop; all zero = whole input */
    unsigned short out_w, out_h;
    char mirror, flip;
    unsigned int pixfmt, compress;
} MI_SclPortAttr;                         /* 24 B, as SetOutputPortParam marshals */

typedef struct { unsigned char raw[MI_BUFINFO_SIZE]; } MI_BufInfo;

typedef int (*fn_MI_SCL_SetOutputPortParam)(unsigned int dev, unsigned int chn, unsigned int port, MI_SclPortAttr *);
typedef int (*fn_MI_SCL_GetOutputPortParam)(unsigned int dev, unsigned int chn, unsigned int port, MI_SclPortAttr *);
typedef int (*fn_MI_SCL_PortOp)(unsigned int dev, unsigned int chn, unsigned int port);
typedef int (*fn_MI_SYS_GetBuf)(MI_ChnPort *, MI_BufInfo *, int *handle);
typedef int (*fn_MI_SYS_PutBuf)(int handle);
typedef int (*fn_MI_SYS_GetFd)(MI_ChnPort *, int *fd);
typedef int (*fn_MI_SYS_CloseFd)(int fd);
typedef int (*fn_MI_SYS_SetDepth)(unsigned short soc, MI_ChnPort *, unsigned int user, unsigned int buf);

#endif
