/* ipu_rt.c - MI_IPU runtime wrapper; see ipu_rt.h and README.md. */
#include <stdio.h>
#include <string.h>
#include <dlfcn.h>
#include <sys/stat.h>
#include "ipu_rt.h"

/* The lib calls this to pull model bytes; ctx is the path passed to
 * CreateDevice/CreateCHN (confirmed on N803, 2026-11-10). The Infinity6C
 * runtime never reads the firmware through it (README.md). */
static int read_cb(void *data, int offset, int size, char *ctx)
{
    if (!size) return 0;                    /* nothing to read (no firmware) */
    if (size < 0 || !ctx || !*ctx) return -1;
    FILE *f = fopen(ctx, "rb");
    if (!f) return -1;
    if (fseek(f, offset, SEEK_SET)) { fclose(f); return -1; }
    size_t n = fread(data, 1, (size_t)size, f);
    fclose(f);
    return n == (size_t)size ? 0 : -1;
}

#define SYM(n) do { \
    rt->n = (fn_MI_IPU_##n) dlsym(rt->h_ipu, "MI_IPU_" #n); \
    if (!rt->n) { fprintf(stderr, "ipu: dlsym MI_IPU_" #n ": %s\n", dlerror()); return -1; } \
} while (0)

static int load_libs(ipu_rt *rt)
{
    /* libmi_ipu.so resolves against the rest of the MI stack: load its deps
     * into the global scope first (the order raptor-hal's loader uses). */
    static const char *deps[] = { "libcam_os_wrapper.so", "libcam_fs_wrapper.so",
                                  "libmi_common.so", "libmi_sys.so" };
    for (unsigned i = 0; i < sizeof deps / sizeof *deps; i++) {
        void *d = dlopen(deps[i], RTLD_NOW | RTLD_GLOBAL);
        if (!d) { fprintf(stderr, "ipu: dlopen %s: %s\n", deps[i], dlerror()); return -1; }
        if (!strcmp(deps[i], "libmi_sys.so")) rt->h_sys = d;
    }
    rt->h_ipu = dlopen("libmi_ipu.so", RTLD_NOW | RTLD_GLOBAL);
    if (!rt->h_ipu) { fprintf(stderr, "ipu: dlopen libmi_ipu.so: %s\n", dlerror()); return -1; }
    SYM(CreateDevice); SYM(DestroyDevice); SYM(CreateCHN); SYM(DestroyCHN);
    SYM(GetInOutTensorDesc); SYM(GetInputTensors); SYM(PutInputTensors);
    SYM(GetOutputTensors); SYM(PutOutputTensors); SYM(Invoke);
    rt->SysInit = (fn_MI_SYS_Init) dlsym(rt->h_sys, "MI_SYS_Init");
    rt->SysExit = (fn_MI_SYS_Exit) dlsym(rt->h_sys, "MI_SYS_Exit");
    if (!rt->SysInit || !rt->SysExit) { fprintf(stderr, "ipu: dlsym MI_SYS_Init/Exit\n"); return -1; }
    *(void **)&rt->FlushInvCache = dlsym(rt->h_sys, "MI_SYS_FlushInvCache");
    if (!rt->FlushInvCache) { fprintf(stderr, "ipu: dlsym MI_SYS_FlushInvCache\n"); return -1; }
    return 0;
}

/* One channel on the model. MI_IPU_ChnAttr's second and third words are the
 * output and input buffer depths (SigmaStar's u32OutputBufDepth,
 * u32InputBufDepth; divinus calls them usrDepth and bufDepth). Input depth 0:
 * MI allocates no input buffer and every Invoke brings its own (zero copy). */
static int chn_open(ipu_rt *rt, unsigned int in_depth)
{
    MI_IPU_ChnAttr ca;
    int r;

    memset(&ca, 0, sizeof ca);
    ca.usrDepth = 1; ca.bufDepth = in_depth; ca.maxBatch = 1;
    if ((r = rt->CreateCHN(&rt->chn, &ca, read_cb, (char *)rt->model))) {
        /* 54: "Model version doesn't match this platform" (README.md) */
        fprintf(stderr, "ipu: CreateCHN(%s) = %d\n", rt->model, r); return -1;
    }
    rt->chn_ok = 1;
    rt->in_depth = in_depth;

    if ((r = rt->GetInOutTensorDesc(rt->chn, &rt->desc))) {
        fprintf(stderr, "ipu: GetInOutTensorDesc = %d\n", r); return -1;
    }
    memset(&rt->in, 0, sizeof rt->in);
    if (in_depth) {
        if ((r = rt->GetInputTensors(rt->chn, &rt->in))) {
            fprintf(stderr, "ipu: GetInputTensors = %d\n", r); return -1;
        }
        rt->in_ok = 1;
    } else {
        rt->in.count = rt->desc.inCnt;
    }
    if ((r = rt->GetOutputTensors(rt->chn, &rt->out))) {
        fprintf(stderr, "ipu: GetOutputTensors = %d\n", r); return -1;
    }
    rt->out_ok = 1;
    return 0;
}

static void chn_close(ipu_rt *rt)
{
    if (rt->in_ok)  rt->PutInputTensors(rt->chn, &rt->in);
    if (rt->out_ok) rt->PutOutputTensors(rt->chn, &rt->out);
    if (rt->chn_ok) rt->DestroyCHN(rt->chn);
    rt->in_ok = rt->out_ok = rt->chn_ok = 0;
}

int ipu_rt_open(ipu_rt *rt, const char *fw, const char *model, unsigned int dynbuf)
{
    static char no_fw[1];   /* "" in writable memory: the lib gets a char * */
    unsigned int fw_size = 0;
    struct stat st;
    int r;

    memset(rt, 0, sizeof *rt);
    rt->cache_mode = 3;     /* Invoke does not write the input back (README.md) */
    /* The IPU firmware is optional: the Infinity6C runtime never reads the
     * file (README.md). Without one, CreateDevice gets an empty path and
     * size 0, as it does for an empty file. */
    if (fw && *fw) {
        if (stat(fw, &st)) { perror(fw); return -1; }
        fw_size = (unsigned int)st.st_size;
    } else {
        fw = no_fw;
    }
    if (load_libs(rt)) return -1;

    if ((r = rt->SysInit(0))) { fprintf(stderr, "ipu: MI_SYS_Init = %d\n", r); return -1; }
    rt->sys_ok = 1;

    /* The model's variable buffer sets DevAttr.maxDynBufSize: too small and
     * Invoke fails (9), too big and it holds MMA for nothing. On drop 1230
     * GetOfflineModeStaticInfo(readFn, path, info) reads the model header and
     * fills a 92-byte info; word 0 is the variable buffer (0x196000 for the
     * JL12D2 model), word 1 the model size. */
    if (!dynbuf) {
        int (*static_info)(MI_IPU_ReadFn, char *, unsigned int *) =
            (int (*)(MI_IPU_ReadFn, char *, unsigned int *))dlsym(rt->h_ipu, "MI_IPU_GetOfflineModeStaticInfo");
        unsigned int info[64];
        memset(info, 0, sizeof info);
        if (static_info && !static_info(read_cb, (char *)model, info) && info[0])
            dynbuf = info[0];
    }
    rt->dynbuf = dynbuf ? dynbuf : 4u << 20;

    MI_IPU_DevAttr dev;
    memset(&dev, 0, sizeof dev);
    dev.maxDynBufSize = rt->dynbuf;
    dev.yuv420Walign = 2; dev.yuv420Halign = 2; dev.rgbWalign = 1;
    if ((r = rt->CreateDevice(&dev, read_cb, (char *)fw, fw_size))) {
        fprintf(stderr, "ipu: CreateDevice(%s) = %d\n", *fw ? fw : "no firmware", r); return -1;
    }
    rt->dev_ok = 1;
    rt->model = model;
    return chn_open(rt, 1);
}

int ipu_rt_invoke(ipu_rt *rt)
{
    if (rt->cache_mode & 1)
        for (unsigned i = 0; i < rt->desc.inCnt && i < 60; i++)
            if (rt->in.tensor[i].data[0])
                rt->FlushInvCache(rt->in.tensor[i].data[0], rt->desc.inDesc[i].bufSize);
    int r = rt->Invoke(rt->chn, &rt->in, &rt->out);
    if (!r && (rt->cache_mode & 2))
        for (unsigned i = 0; i < rt->desc.outCnt && i < 60; i++)
            if (rt->out.tensor[i].data[0])
                rt->FlushInvCache(rt->out.tensor[i].data[0], rt->desc.outDesc[i].bufSize);
    return r;
}

int ipu_rt_rechannel(ipu_rt *rt, unsigned int in_depth)
{
    chn_close(rt);
    return chn_open(rt, in_depth);
}

void ipu_rt_close(ipu_rt *rt)
{
    chn_close(rt);
    if (rt->dev_ok) rt->DestroyDevice();
    if (rt->sys_ok) rt->SysExit(0);
    if (rt->h_ipu)  dlclose(rt->h_ipu);
    rt->in_ok = rt->out_ok = rt->chn_ok = rt->dev_ok = rt->sys_ok = 0;
    rt->h_ipu = NULL;
}

static void dump1(const char *tag, unsigned i, const MI_IPU_TensorDesc *d)
{
    printf("%s[%u] %-28s fmt=%u dim=%u shape=[", tag, i, d->name, d->format, d->dimension);
    for (unsigned k = 0; k < d->dimension && k < 10; k++)
        printf(k ? ",%u" : "%u", d->shape[k]);
    printf("] inner=%u scale=%.8g zp=%lld buf=%u abuf=%d walign=%u halign=%u nchw=%d\n",
           d->innerMost, (double)d->scalar, d->zeroPnt, d->bufSize, d->alignedBufSize,
           d->inWalign, d->inHalign, d->nchwModeOn);
}

void ipu_rt_dump_desc(const ipu_rt *rt)
{
    for (unsigned i = 0; i < rt->desc.inCnt && i < 60; i++) dump1("IN ", i, &rt->desc.inDesc[i]);
    for (unsigned i = 0; i < rt->desc.outCnt && i < 60; i++) dump1("OUT", i, &rt->desc.outDesc[i]);
}

int ipu_rt_load_nv12(ipu_rt *rt, const unsigned char *nv12, unsigned int w, unsigned int h,
                     int swap_uv)
{
    const MI_IPU_TensorDesc *d = &rt->desc.inDesc[0];
    unsigned char *dst = rt->in.tensor[0].data[0];
    if (!rt->desc.inCnt || !dst) return -1;

    /* The input row stride: bufSize = stride * h * 3/2 for NV12. A packed
     * 800x480 model input has bufSize 576000, so stride == w there. */
    unsigned int stride = (unsigned int)((unsigned long long)d->bufSize * 2 / 3 / h);
    if (stride < w) { fprintf(stderr, "ipu: input %ux%u does not fit buf %u\n", w, h, d->bufSize); return -1; }

    for (unsigned y = 0; y < h; y++)
        memcpy(dst + (size_t)y * stride, nv12 + (size_t)y * w, w);
    unsigned char *duv = dst + (size_t)stride * h;
    const unsigned char *suv = nv12 + (size_t)w * h;
    for (unsigned y = 0; y < h / 2; y++) {
        if (!swap_uv) {
            memcpy(duv + (size_t)y * stride, suv + (size_t)y * w, w);
        } else {
            const unsigned char *s = suv + (size_t)y * w;
            unsigned char *o = duv + (size_t)y * stride;
            for (unsigned x = 0; x < w; x += 2) { o[x] = s[x + 1]; o[x + 1] = s[x]; }
        }
    }
    return 0;
}
