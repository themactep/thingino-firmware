/* yolo.h - YOLOv5 (anchor-based, v6+ head) decode + NMS for SGS IPU outputs.
 *
 * Each head is one IPU output tensor [1, na, H, W, 5+nc] of quantised logits
 * (INT16 on the OEM models): real = (q - zp) * scale. The v6+
 * decode (SPPF era, which the OEM models are) is
 *   xy = (2*sig(t) - 0.5 + grid) * stride,  wh = (2*sig(t))^2 * anchor,
 *   score = sig(obj) * sig(best class).
 * No MI dependency: builds and tests on the host.
 */
#ifndef YOLO_H
#define YOLO_H

typedef struct {
    float x0, y0, x1, y1;   /* model-input pixels */
    float score;
    int   cls;
} yolo_det;

typedef struct {
    const void *data;       /* the head tensor as the IPU returned it */
    int   elem;             /* bytes per element: 2 (INT16) or 1 (INT8) */
    int   na, h, w, nch;    /* anchors, grid rows, grid cols, 5 + nc */
    int   inner;            /* elements from one cell to the next (>= nch) */
    float scale;            /* dequant scale */
    long long zp;           /* dequant zero point */
    int   stride;           /* input pixels per grid cell */
    float anchors[3][2];    /* anchor w,h in input pixels */
} yolo_head;

typedef struct {
    float conf;             /* keep sig(obj)*sig(cls) >= conf */
    float iou;              /* NMS IoU threshold */
    int   agnostic;         /* 1: NMS across classes */
    int   max_cand;         /* candidate cap before NMS (0 = 4096) */
} yolo_params;

/* The stock YOLOv5 anchors for strides 8, 16, 32 (pixels). */
extern const float yolo_v5_default_anchors[3][3][2];

/* Decode nh heads, run NMS, write at most max boxes (best first) to out.
 * Returns the number written, or -1 on bad input. */
int yolo_v5_decode(const yolo_head *heads, int nh, const yolo_params *p,
                   yolo_det *out, int max);

#endif
