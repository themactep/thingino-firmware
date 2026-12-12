/* ipu_rt.h - a thin MI_IPU runtime wrapper for Infinity6C (dlopen, one channel).
 *
 * Wraps the validated bring-up flow (README.md): the MI deps in global scope,
 * MI_SYS_Init(0), CreateDevice (the firmware file optional), CreateCHN(model),
 * GetInOutTensorDesc, GetInputTensors / GetOutputTensors once, then Invoke per
 * frame.
 */
#ifndef IPU_RT_H
#define IPU_RT_H

#include "mi_ipu.h"

typedef struct {
    void *h_ipu, *h_sys;
    fn_MI_IPU_CreateDevice       CreateDevice;
    fn_MI_IPU_DestroyDevice      DestroyDevice;
    fn_MI_IPU_CreateCHN          CreateCHN;
    fn_MI_IPU_DestroyCHN         DestroyCHN;
    fn_MI_IPU_GetInOutTensorDesc GetInOutTensorDesc;
    fn_MI_IPU_GetInputTensors    GetInputTensors;
    fn_MI_IPU_PutInputTensors    PutInputTensors;
    fn_MI_IPU_GetOutputTensors   GetOutputTensors;
    fn_MI_IPU_PutOutputTensors   PutOutputTensors;
    fn_MI_IPU_Invoke             Invoke;
    fn_MI_SYS_Init               SysInit;
    fn_MI_SYS_Exit               SysExit;
    int (*FlushInvCache)(void *va, unsigned int size);   /* 2 args on 1230 */

    /* Cache maintenance around Invoke (bits): 1 = write the input tensor back
     * before Invoke, 2 = invalidate the outputs after it. README.md says which
     * the 1230 runtime needs. */
    int cache_mode;
    unsigned int dynbuf;            /* DevAttr.work_buf_bytes as used */
    const char *model;              /* for CreateCHN's read callback */
    unsigned int in_depth;          /* the channel's input buffer depth */

    unsigned int chn;
    MI_IPU_TensorDescSet desc;      /* ~43 KB: keep the struct off the stack */
    MI_IPU_TensorVector in, out;
    int sys_ok, dev_ok, chn_ok, in_ok, out_ok;
} ipu_rt;

/* fw: the IPU firmware file for CreateDevice, or NULL or "" for none (the
 * Infinity6C runtime never reads it). dynbuf: DevAttr.work_buf_bytes, >= the
 * model's variable buffer (0 = read it from the model header, else 4 MiB). */
int  ipu_rt_open(ipu_rt *rt, const char *fw, const char *model, unsigned int dynbuf);
int  ipu_rt_invoke(ipu_rt *rt);
void ipu_rt_close(ipu_rt *rt);
void ipu_rt_dump_desc(const ipu_rt *rt);

/* Copy a packed NV12 frame (w x h, Y then interleaved UV) into input tensor 0,
 * honouring the tensor's row alignment. swap_uv writes NV21 instead. */
int  ipu_rt_load_nv12(ipu_rt *rt, const unsigned char *nv12, unsigned int w,
                      unsigned int h, int swap_uv);

/* Re-create the channel with input buffer depth in_depth. MI allocates the
 * input buffer (the model's input size in MMA, 576000 B for an 800x480 NV12
 * model) at CreateCHN, and PutInputTensors does not return it; zero copy points
 * input tensor 0 at each frame and needs none, so it re-creates the channel
 * with depth 0 (rt->in then holds the count and NULL buffers). Depth 1 brings
 * the buffer back for the copy path. The output tensors are new: re-read
 * rt->out. 0 on success; on failure the channel is gone. */
int  ipu_rt_rechannel(ipu_rt *rt, unsigned int in_depth);

#endif
