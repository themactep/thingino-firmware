/* yolo.c - YOLOv5 decode + NMS; see yolo.h. */
#include <math.h>
#include <stdlib.h>
#include <string.h>
#include "yolo.h"

const float yolo_v5_default_anchors[3][3][2] = {
    { { 10, 13 }, { 16, 30 }, { 33, 23 } },        /* P3, stride 8 */
    { { 30, 61 }, { 62, 45 }, { 59, 119 } },       /* P4, stride 16 */
    { { 116, 90 }, { 156, 198 }, { 373, 326 } },   /* P5, stride 32 */
};

static inline float sigm(float x) { return 1.0f / (1.0f + expf(-x)); }

static inline long long qat(const yolo_head *hd, long i)
{
    return hd->elem == 2 ? (long long)((const short *)hd->data)[i]
                         : (long long)((const signed char *)hd->data)[i];
}

static int by_score(const void *a, const void *b)
{
    float sa = ((const yolo_det *)a)->score, sb = ((const yolo_det *)b)->score;
    return (sa < sb) - (sa > sb);
}

static float iou(const yolo_det *a, const yolo_det *b)
{
    float ix = fminf(a->x1, b->x1) - fmaxf(a->x0, b->x0);
    float iy = fminf(a->y1, b->y1) - fmaxf(a->y0, b->y0);
    if (ix <= 0 || iy <= 0) return 0;
    float in = ix * iy;
    float ua = (a->x1 - a->x0) * (a->y1 - a->y0) + (b->x1 - b->x0) * (b->y1 - b->y0) - in;
    return ua > 0 ? in / ua : 0;
}

int yolo_v5_decode(const yolo_head *heads, int nh, const yolo_params *p, yolo_det *out, int max)
{
    int cap = p->max_cand > 0 ? p->max_cand : 4096, n = 0;
    yolo_det *cand;

    if (!heads || nh <= 0 || !p || p->conf <= 0 || p->conf >= 1) return -1;
    cand = malloc(sizeof *cand * (size_t)cap);
    if (!cand) return -1;

    /* sig(obj) * sig(cls) >= conf needs sig(obj) >= conf, so a cell whose
     * objectness logit is below logit(conf) cannot pass: test that in the
     * quantised domain before any float work. */
    float lconf = logf(p->conf / (1.0f - p->conf));

    for (int k = 0; k < nh; k++) {
        const yolo_head *hd = &heads[k];
        int nc = hd->nch - 5;
        if (nc < 1 || hd->inner < hd->nch || hd->scale <= 0) { free(cand); return -1; }
        long long qthr = (long long)ceilf(lconf / hd->scale) + hd->zp;

        for (int a = 0; a < hd->na; a++)
            for (int gy = 0; gy < hd->h; gy++)
                for (int gx = 0; gx < hd->w; gx++) {
                    long base = ((long)(a * hd->h + gy) * hd->w + gx) * hd->inner;
                    if (qat(hd, base + 4) < qthr) continue;

                    long long qbest = qat(hd, base + 5);
                    int cbest = 0;
                    for (int c = 1; c < nc; c++) {
                        long long q = qat(hd, base + 5 + c);
                        if (q > qbest) { qbest = q; cbest = c; }
                    }
                    float obj = sigm((float)(qat(hd, base + 4) - hd->zp) * hd->scale);
                    float score = obj * sigm((float)(qbest - hd->zp) * hd->scale);
                    if (score < p->conf) continue;

                    float tx = sigm((float)(qat(hd, base + 0) - hd->zp) * hd->scale);
                    float ty = sigm((float)(qat(hd, base + 1) - hd->zp) * hd->scale);
                    float tw = sigm((float)(qat(hd, base + 2) - hd->zp) * hd->scale);
                    float th = sigm((float)(qat(hd, base + 3) - hd->zp) * hd->scale);
                    float cx = (tx * 2.0f - 0.5f + (float)gx) * (float)hd->stride;
                    float cy = (ty * 2.0f - 0.5f + (float)gy) * (float)hd->stride;
                    float bw = (tw * 2.0f) * (tw * 2.0f) * hd->anchors[a][0];
                    float bh = (th * 2.0f) * (th * 2.0f) * hd->anchors[a][1];

                    yolo_det d = { cx - bw / 2, cy - bh / 2, cx + bw / 2, cy + bh / 2, score, cbest };
                    if (n < cap) {
                        cand[n++] = d;
                    } else {            /* full: replace the weakest */
                        int lo = 0;
                        for (int i = 1; i < n; i++) if (cand[i].score < cand[lo].score) lo = i;
                        if (d.score > cand[lo].score) cand[lo] = d;
                    }
                }
    }

    qsort(cand, (size_t)n, sizeof *cand, by_score);
    int kept = 0;
    for (int i = 0; i < n && kept < max; i++) {
        int drop = 0;
        for (int j = 0; j < kept; j++)
            if ((p->agnostic || out[j].cls == cand[i].cls) && iou(&out[j], &cand[i]) > p->iou) {
                drop = 1;
                break;
            }
        if (!drop) out[kept++] = cand[i];
    }
    free(cand);
    return kept;
}
