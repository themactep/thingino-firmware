/* mi_ipu.h - reconstructed SigmaStar MI_IPU API for Infinity6C.
 *
 * The 11 MI_IPU_* entry points are the exports of libmi_ipu.so. The struct
 * layout is reconstructed from OpenIPC divinus src/hal/star/i6c_ipu.h (MIT),
 * which dlopens the same lib and binds the same symbols. Field names follow
 * divinus; the exact layout is RECONSTRUCTED - verify it against the
 * GetInOutTensorDesc output on a new drop or SoC.
 */
#ifndef MI_IPU_H
#define MI_IPU_H

typedef int (*MI_IPU_ReadFn)(void *data, int offset, int size, char *ctx);

typedef enum {
    MI_IPU_FMT_U8 = 0, MI_IPU_FMT_NV12, MI_IPU_FMT_INT8, MI_IPU_FMT_FP32,
    MI_IPU_FMT_ARGB8888, MI_IPU_FMT_GRAY, MI_IPU_FMT_COMPLEX64
} MI_IPU_Fmt;                       /* enum order from divinus; values [U] */

typedef struct {
    unsigned int maxDynBufSize, yuv420Walign, yuv420Halign, rgbWalign, reserved[8];
} MI_IPU_DevAttr;

typedef struct {
    unsigned int subnet, usrDepth, bufDepth, maxBatch, reserved[8];
} MI_IPU_ChnAttr;

typedef struct {
    unsigned int dimension;
    unsigned int format;            /* MI_IPU_Fmt */
    unsigned int shape[10];
    char         name[256];
    unsigned int innerMost;
    float        scalar;            /* quant scale */
    long long    zeroPnt;           /* quant zero point */
    int          alignedBufSize;
    unsigned int bufSize;
    unsigned int inWalign, inHalign;
    int          nchwModeOn;
    unsigned int reserved[4];
} MI_IPU_TensorDesc;

typedef struct {
    unsigned int inCnt, outCnt;
    MI_IPU_TensorDesc inDesc[60], outDesc[60];
} MI_IPU_TensorDescSet;

typedef struct { void *data[2]; unsigned long long phyAddr[2]; } MI_IPU_Tensor;
typedef struct { unsigned int count; MI_IPU_Tensor tensor[60]; } MI_IPU_TensorVector;

/* function-pointer types for the exported symbols (resolved via dlsym) */
typedef int (*fn_MI_IPU_CreateDevice)(MI_IPU_DevAttr *, MI_IPU_ReadFn, char *, unsigned int);
typedef int (*fn_MI_IPU_DestroyDevice)(void);
typedef int (*fn_MI_IPU_CreateCHN)(unsigned int *, MI_IPU_ChnAttr *, MI_IPU_ReadFn, char *);
typedef int (*fn_MI_IPU_DestroyCHN)(unsigned int);
typedef int (*fn_MI_IPU_GetInOutTensorDesc)(unsigned int, MI_IPU_TensorDescSet *);
typedef int (*fn_MI_IPU_GetInputTensors)(unsigned int, MI_IPU_TensorVector *);
typedef int (*fn_MI_IPU_PutInputTensors)(unsigned int, MI_IPU_TensorVector *);
typedef int (*fn_MI_IPU_GetOutputTensors)(unsigned int, MI_IPU_TensorVector *);
typedef int (*fn_MI_IPU_PutOutputTensors)(unsigned int, MI_IPU_TensorVector *);
typedef int (*fn_MI_IPU_Invoke)(unsigned int, MI_IPU_TensorVector *, MI_IPU_TensorVector *);

/* MI_SYS must be initialised before any MI_IPU call (chip id = 0 on i6c);
 * signature from divinus src/hal/star/i6c_sys.h. */
typedef int (*fn_MI_SYS_Init)(unsigned short chip);
typedef int (*fn_MI_SYS_Exit)(unsigned short chip);

#endif /* MI_IPU_H */
