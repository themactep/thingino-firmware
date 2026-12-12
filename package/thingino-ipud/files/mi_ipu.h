/* mi_ipu.h - types and function-pointer types for ipud's use of libmi_ipu.so
 * (and the two libmi_sys.so calls that must bracket it).
 *
 * SPDX-License-Identifier: MIT
 * Copyright (c) 2026 the thingino SigmaStar port contributors
 *
 * ipud reaches the IPU library through dlopen and dlsym, so this file holds
 * no prototypes: only the records the library reads and fills, the read
 * callback it calls, and one function-pointer type per export ipud resolves.
 * The layouts are the ones ipud runs with on the 1230 release's libraries
 * (ARM EABI: 32-bit pointers, long long aligned to 8); the asserts at the end
 * pin them. The member names are this file's own.
 * Every MI_IPU_* call returns 0 on success.
 */
#ifndef MI_IPU_H
#define MI_IPU_H

#include <stddef.h>

/* The library pulls the model image through this: size bytes at offset into
 * data. ctx is the string the caller passed alongside the callback. */
typedef int (*MI_IPU_ReadFn)(void *data, int offset, int size, char *ctx);

/* A tensor's element format, as the library reports it (a plain number in
 * MI_IPU_TensorDesc.format). Only the values seen on hardware are named. */
typedef enum {
    MI_IPU_FMT_U8    = 0,
    MI_IPU_FMT_NV12  = 1,   /* the NV12 input of the YOLO models ipud runs */
    MI_IPU_FMT_INT16 = 2,   /* the 16-bit output heads of those models */
} MI_IPU_Fmt;

/* Device attributes, given at device creation. 48 bytes. */
typedef struct {
    unsigned int work_buf_bytes;     /* the variable (working) buffer, bytes */
    unsigned int yuv_w_align;
    unsigned int yuv_h_align;
    unsigned int rgb_w_align;
    unsigned int rsvd[8];
} MI_IPU_DevAttr;

/* Channel attributes, given at channel creation. 48 bytes. */
typedef struct {
    unsigned int word0;             /* meaning not measured; ipud leaves it 0 */
    unsigned int out_depth;
    unsigned int in_depth;
    unsigned int batch_max;
    unsigned int rsvd[8];
} MI_IPU_ChnAttr;

/* One tensor's description. 360 bytes. */
typedef struct {
    unsigned int ndim;         /* how many entries of shape are used */
    unsigned int fmt;            /* an MI_IPU_Fmt value */
    unsigned int dims[10];
    char name[256];
    unsigned int inner_bytes;         /* bytes per element group, innermost dim */
    float q_scale;                   /* quantisation scale */
    long long q_zero;              /* quantisation zero point */
    int aligned_bytes;
    unsigned int bytes;
    unsigned int w_align;
    unsigned int h_align;
    int nchw;
    unsigned int rsvd[4];
    unsigned int pad;               /* to the record's 8-byte alignment */
} MI_IPU_TensorDesc;

#define MI_IPU_MAX_TENSORS 60

/* Every input and output description of a channel. 43208 bytes. */
typedef struct {
    unsigned int n_in;
    unsigned int n_out;
    MI_IPU_TensorDesc in[MI_IPU_MAX_TENSORS];
    MI_IPU_TensorDesc out[MI_IPU_MAX_TENSORS];
} MI_IPU_TensorDescSet;

/* One tensor's buffer: up to two planes. 24 bytes on the target. */
typedef struct {
    void *virt[2];                  /* virtual addresses */
    unsigned long long phys[2];  /* physical addresses */
} MI_IPU_Tensor;

/* A set of tensor buffers. 1448 bytes on the target. */
typedef struct {
    unsigned int n;
    unsigned int pad;               /* tensors[] starts 8-aligned */
    MI_IPU_Tensor tensors[MI_IPU_MAX_TENSORS];
} MI_IPU_TensorVector;

/* The exports ipud resolves; all return int, 0 on success. */
typedef int (*fn_MI_IPU_CreateDevice)(MI_IPU_DevAttr *attr, MI_IPU_ReadFn read,
                                      char *firmware, unsigned int firmware_size);
typedef int (*fn_MI_IPU_DestroyDevice)(void);
typedef int (*fn_MI_IPU_CreateCHN)(unsigned int *chn, MI_IPU_ChnAttr *attr,
                                   MI_IPU_ReadFn read, char *model_path);
typedef int (*fn_MI_IPU_DestroyCHN)(unsigned int chn);
typedef int (*fn_MI_IPU_GetInOutTensorDesc)(unsigned int chn, MI_IPU_TensorDescSet *set);
typedef int (*fn_MI_IPU_GetInputTensors)(unsigned int chn, MI_IPU_TensorVector *in);
typedef int (*fn_MI_IPU_PutInputTensors)(unsigned int chn, MI_IPU_TensorVector *in);
typedef int (*fn_MI_IPU_GetOutputTensors)(unsigned int chn, MI_IPU_TensorVector *out);
typedef int (*fn_MI_IPU_PutOutputTensors)(unsigned int chn, MI_IPU_TensorVector *out);
typedef int (*fn_MI_IPU_Invoke)(unsigned int chn, MI_IPU_TensorVector *in,
                                MI_IPU_TensorVector *out);

/* libmi_sys.so: Init must run before any IPU call. soc is 0 on this chip. */
typedef int (*fn_MI_SYS_Init)(unsigned short soc);
typedef int (*fn_MI_SYS_Exit)(unsigned short soc);

/* The layouts. */
_Static_assert(sizeof(MI_IPU_DevAttr) == 48, "MI_IPU_DevAttr size");
_Static_assert(offsetof(MI_IPU_DevAttr, work_buf_bytes) == 0, "DevAttr.work_buf_bytes");
_Static_assert(offsetof(MI_IPU_DevAttr, yuv_w_align) == 4, "DevAttr.yuv_w_align");
_Static_assert(offsetof(MI_IPU_DevAttr, yuv_h_align) == 8, "DevAttr.yuv_h_align");
_Static_assert(offsetof(MI_IPU_DevAttr, rgb_w_align) == 12, "DevAttr.rgb_w_align");
_Static_assert(offsetof(MI_IPU_DevAttr, rsvd) == 16, "DevAttr.rsvd");

_Static_assert(sizeof(MI_IPU_ChnAttr) == 48, "MI_IPU_ChnAttr size");
_Static_assert(offsetof(MI_IPU_ChnAttr, word0) == 0, "ChnAttr.word0");
_Static_assert(offsetof(MI_IPU_ChnAttr, out_depth) == 4, "ChnAttr.out_depth");
_Static_assert(offsetof(MI_IPU_ChnAttr, in_depth) == 8, "ChnAttr.in_depth");
_Static_assert(offsetof(MI_IPU_ChnAttr, batch_max) == 12, "ChnAttr.batch_max");
_Static_assert(offsetof(MI_IPU_ChnAttr, rsvd) == 16, "ChnAttr.rsvd");

_Static_assert(sizeof(MI_IPU_TensorDesc) == 360, "MI_IPU_TensorDesc size");
_Static_assert(offsetof(MI_IPU_TensorDesc, ndim) == 0, "TensorDesc.ndim");
_Static_assert(offsetof(MI_IPU_TensorDesc, fmt) == 4, "TensorDesc.fmt");
_Static_assert(offsetof(MI_IPU_TensorDesc, dims) == 8, "TensorDesc.dims");
_Static_assert(offsetof(MI_IPU_TensorDesc, name) == 48, "TensorDesc.name");
_Static_assert(offsetof(MI_IPU_TensorDesc, inner_bytes) == 304, "TensorDesc.inner_bytes");
_Static_assert(offsetof(MI_IPU_TensorDesc, q_scale) == 308, "TensorDesc.q_scale");
_Static_assert(offsetof(MI_IPU_TensorDesc, q_zero) == 312, "TensorDesc.q_zero");
_Static_assert(offsetof(MI_IPU_TensorDesc, aligned_bytes) == 320, "TensorDesc.aligned_bytes");
_Static_assert(offsetof(MI_IPU_TensorDesc, bytes) == 324, "TensorDesc.bytes");
_Static_assert(offsetof(MI_IPU_TensorDesc, w_align) == 328, "TensorDesc.w_align");
_Static_assert(offsetof(MI_IPU_TensorDesc, h_align) == 332, "TensorDesc.h_align");
_Static_assert(offsetof(MI_IPU_TensorDesc, nchw) == 336, "TensorDesc.nchw");
_Static_assert(offsetof(MI_IPU_TensorDesc, rsvd) == 340, "TensorDesc.rsvd");
_Static_assert(offsetof(MI_IPU_TensorDesc, pad) == 356, "TensorDesc.pad");

_Static_assert(sizeof(MI_IPU_TensorDescSet) == 43208, "MI_IPU_TensorDescSet size");
_Static_assert(offsetof(MI_IPU_TensorDescSet, n_in) == 0, "TensorDescSet.n_in");
_Static_assert(offsetof(MI_IPU_TensorDescSet, n_out) == 4, "TensorDescSet.n_out");
_Static_assert(offsetof(MI_IPU_TensorDescSet, in) == 8, "TensorDescSet.in");
_Static_assert(offsetof(MI_IPU_TensorDescSet, out) == 21608, "TensorDescSet.out");

/* Pointer-dependent: checked where sizeof(void *) == 4 (the target). */
#define MI_IPU_PTR32(cond) (sizeof(void *) != 4 || (cond))
_Static_assert(MI_IPU_PTR32(sizeof(MI_IPU_Tensor) == 24), "MI_IPU_Tensor size");
_Static_assert(MI_IPU_PTR32(offsetof(MI_IPU_Tensor, virt) == 0), "Tensor.virt");
_Static_assert(MI_IPU_PTR32(offsetof(MI_IPU_Tensor, phys) == 8), "Tensor.phys");

_Static_assert(MI_IPU_PTR32(sizeof(MI_IPU_TensorVector) == 1448), "MI_IPU_TensorVector size");
_Static_assert(MI_IPU_PTR32(offsetof(MI_IPU_TensorVector, n) == 0), "TensorVector.n");
_Static_assert(MI_IPU_PTR32(offsetof(MI_IPU_TensorVector, tensors) == 8), "TensorVector.tensors");
#undef MI_IPU_PTR32

#endif /* MI_IPU_H */
