/* scl_src.h - frames for the IPU from a spare SCL output port (option A).
 *
 * raptor owns SCL dev 0 / chn 0 and configures ports 0-3 as its streams need;
 * a second process may configure, enable and drain an unused one (bench-proven
 * on N803 2026-11-10: README.md). MI_SYS_Init must already have been called
 * (ipu_rt_open does it).
 */
#ifndef SCL_SRC_H
#define SCL_SRC_H

#include "mi_scl_sys.h"

typedef struct {
    void *h_sys, *h_scl;
    fn_MI_SCL_SetOutputPortParam SetPort;
    fn_MI_SCL_GetOutputPortParam GetPort;
    fn_MI_SCL_PortOp Enable, Disable;
    fn_MI_SYS_GetBuf GetBuf;
    fn_MI_SYS_PutBuf PutBuf;
    fn_MI_SYS_GetFd GetFd;
    fn_MI_SYS_CloseFd CloseFd;
    fn_MI_SYS_SetDepth SetDepth;
    MI_ChnPort cp;
    unsigned int w, h;
    int fd, enabled;
} scl_src;

typedef struct {
    int handle;
    unsigned char *y, *uv;              /* mapped in this process by GetBuf */
    unsigned long long phy_y, phy_uv;
    unsigned int stride_y, stride_uv, w, h, pixfmt, bufsize;
    unsigned long long pts;             /* MI's frame pts */
} scl_frame;

/* Resolve the MI_SCL / MI_SYS frame symbols (libs already in global scope). */
int  scl_src_load(scl_src *s);
/* port < 0: the highest of 0..3 that raptor has not configured. Returns the
 * port used, or -1 (none free, or MI refused). */
int  scl_src_open(scl_src *s, int port, unsigned int w, unsigned int h, unsigned int depth);
/* 0 = frame, 1 = timeout, -1 = error (the port went away: raptor restarted?) */
int  scl_src_get(scl_src *s, scl_frame *f, int timeout_ms);
void scl_src_put(scl_src *s, scl_frame *f);
void scl_src_close(scl_src *s);

#endif
