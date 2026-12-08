/* scl_src.c - see scl_src.h. */
#include <errno.h>
#include <stdio.h>
#include <string.h>
#include <dlfcn.h>
#include <sys/select.h>
#include "scl_src.h"

/* MI_SYS_BufInfo_t (488 B) field offsets on drop 1230, read from a GetBuf of an
 * 800x480 NV12 port on N803 (README.md): bufType 0x10 (1 = frame), then the
 * frame data: pixfmt 0x24, width/height u16 at 0x38/0x3a, VA[3] at 0x3c,
 * PA[3] (u64) at 0x48, stride[3] at 0x60, bufSize at 0x6c; pts u64 at 0x00. */
#define BI_PTS      0x00
#define BI_TYPE     0x10
#define BI_PIXFMT   0x24
#define BI_W        0x38
#define BI_H        0x3a
#define BI_VA       0x3c
#define BI_PA       0x48
#define BI_STRIDE   0x60
#define BI_BUFSIZE  0x6c

#define LD(h, var, name) do { \
    *(void **)&s->var = dlsym(h, name); \
    if (!s->var) { fprintf(stderr, "scl: dlsym %s: %s\n", name, dlerror()); return -1; } \
} while (0)

int scl_src_load(scl_src *s)
{
    memset(s, 0, sizeof *s);
    s->fd = -1;
    s->h_sys = dlopen("libmi_sys.so", RTLD_NOW | RTLD_GLOBAL);
    s->h_scl = dlopen("libmi_scl.so", RTLD_NOW | RTLD_GLOBAL);
    if (!s->h_sys || !s->h_scl) { fprintf(stderr, "scl: dlopen: %s\n", dlerror()); return -1; }
    LD(s->h_scl, SetPort, "MI_SCL_SetOutputPortParam");
    LD(s->h_scl, GetPort, "MI_SCL_GetOutputPortParam");
    LD(s->h_scl, Enable, "MI_SCL_EnableOutputPort");
    LD(s->h_scl, Disable, "MI_SCL_DisableOutputPort");
    LD(s->h_sys, GetBuf, "MI_SYS_ChnOutputPortGetBuf");
    LD(s->h_sys, PutBuf, "MI_SYS_ChnOutputPortPutBuf");
    LD(s->h_sys, GetFd, "MI_SYS_GetFd");
    LD(s->h_sys, CloseFd, "MI_SYS_CloseFd");
    LD(s->h_sys, SetDepth, "MI_SYS_SetChnOutputPortDepth");
    return 0;
}

/* Free: never configured in this raptor run (0x0), or left configured exactly as
 * ours by an earlier run of this consumer - a disabled port keeps its param
 * until raptor destroys the SCL device, and raptor never asks for an
 * uncompressed NV12 port at the model's size. */
static int port_free(scl_src *s, int p, unsigned int w, unsigned int h)
{
    MI_SclPortAttr pa;
    memset(&pa, 0, sizeof pa);
    if (s->GetPort(0, 0, (unsigned)p, &pa)) return -1;      /* no SCL channel: raptor down */
    if (!pa.out_w && !pa.out_h) return 1;
    return pa.out_w == w && pa.out_h == h && pa.pixfmt == MI_PIXFMT_NV12 &&
           pa.compress == MI_COMPR_NONE;
}

int scl_src_open(scl_src *s, int port, unsigned int w, unsigned int h, unsigned int depth)
{
    MI_SclPortAttr pa;
    int r;

    if (port < 0) {
        for (int p = 3; p >= 0 && port < 0; p--) {
            int f = port_free(s, p, w, h);
            if (f < 0) return -1;
            if (f) port = p;
        }
        if (port < 0) { fprintf(stderr, "scl: no free SCL output port (raptor uses 0-3)\n"); return -1; }
    } else if (port_free(s, port, w, h) != 1) {
        fprintf(stderr, "scl: port %d is in use or SCL is down\n", port);
        return -1;
    }
    /* ports 2 and 3 take at most 1920 wide (raptor-hal i6c_fs_port_takes_width) */
    if (port >= 2 && w > 1920) { fprintf(stderr, "scl: port %d is narrow (<= 1920)\n", port); return -1; }

    memset(&pa, 0, sizeof pa);
    pa.out_w = (unsigned short)w;
    pa.out_h = (unsigned short)h;
    pa.pixfmt = MI_PIXFMT_NV12;
    pa.compress = MI_COMPR_NONE;
    if ((r = s->SetPort(0, 0, (unsigned)port, &pa))) { fprintf(stderr, "scl: SetOutputPortParam(%d) = %d\n", port, r); return -1; }
    if ((r = s->Enable(0, 0, (unsigned)port))) { fprintf(stderr, "scl: EnableOutputPort(%d) = %d\n", port, r); return -1; }
    s->enabled = 1;
    s->cp.module = MI_MOD_SCL; s->cp.device = 0; s->cp.channel = 0; s->cp.port = (unsigned)port;
    s->w = w; s->h = h;
    if ((r = s->SetDepth(0, &s->cp, depth ? depth : 1, (depth ? depth : 1) + 2)))
        fprintf(stderr, "scl: SetChnOutputPortDepth = %d\n", r);
    if ((r = s->GetFd(&s->cp, &s->fd)) || s->fd < 0) {
        fprintf(stderr, "scl: GetFd = %d\n", r);
        s->fd = -1;
        scl_src_close(s);
        return -1;
    }
    return port;
}

int scl_src_get(scl_src *s, scl_frame *f, int timeout_ms)
{
    MI_BufInfo bi;
    fd_set fds;
    struct timeval tv = { timeout_ms / 1000, (timeout_ms % 1000) * 1000 };
    int r;

    if (s->fd < 0) return -1;
    FD_ZERO(&fds);
    FD_SET(s->fd, &fds);
    r = select(s->fd + 1, &fds, NULL, NULL, &tv);
    if (r == 0) return 1;
    if (r < 0) return errno == EINTR ? 1 : -1;     /* a signal (SIGTERM) is not a dead port */

    memset(&bi, 0, sizeof bi);
    if ((r = s->GetBuf(&s->cp, &bi, &f->handle))) return r == -1 ? -1 : 1;

    unsigned int type, va[2], st[2];
    unsigned short w, h;
    memcpy(&type, bi.raw + BI_TYPE, 4);
    memcpy(&f->pixfmt, bi.raw + BI_PIXFMT, 4);
    memcpy(&w, bi.raw + BI_W, 2);
    memcpy(&h, bi.raw + BI_H, 2);
    memcpy(va, bi.raw + BI_VA, 8);
    memcpy(&f->phy_y, bi.raw + BI_PA, 8);
    memcpy(&f->phy_uv, bi.raw + BI_PA + 8, 8);
    memcpy(st, bi.raw + BI_STRIDE, 8);
    memcpy(&f->bufsize, bi.raw + BI_BUFSIZE, 4);
    memcpy(&f->pts, bi.raw + BI_PTS, 8);
    f->w = w; f->h = h;
    f->y = (unsigned char *)(unsigned long)va[0];
    f->uv = (unsigned char *)(unsigned long)va[1];
    f->stride_y = st[0]; f->stride_uv = st[1];

    if (type != 1 || f->pixfmt != MI_PIXFMT_NV12 || w != s->w || h != s->h || !f->y || !f->uv) {
        fprintf(stderr, "scl: unexpected buffer: type %u fmt %u %ux%u va %p/%p\n",
                type, f->pixfmt, w, h, (void *)f->y, (void *)f->uv);
        s->PutBuf(f->handle);
        return 1;
    }
    return 0;
}

void scl_src_put(scl_src *s, scl_frame *f)
{
    s->PutBuf(f->handle);
}

void scl_src_close(scl_src *s)
{
    if (s->fd >= 0) { s->CloseFd(s->fd); s->fd = -1; }
    if (s->enabled) {
        /* depth back to 0 before the port goes, as the vendor recommends */
        s->SetDepth(0, &s->cp, 0, 3);
        s->Disable(0, 0, s->cp.port);
        s->enabled = 0;
    }
}
