/* ipud.c - on-camera YOLO detection on the Infinity6C IPU.
 *
 * Frames come from a spare SCL output port at the model's input size (NV12,
 * scl_src.c), run through MI_IPU (ipu_rt.c), and are decoded (yolo.c). The
 * results go to the detection front end shared with detectd (thingino-detect's
 * detfront.c): the status file the WebUI reads, the socket (/run/ipud.sock),
 * MQTT, the ONVIF event files and the presence hook (Frigate).
 * Box coordinates are normalised to the full frame (the SCL port scales the
 * whole sensor image, so they map onto every stream).
 *
 * MQTT broker settings come from the environment (the init script reads them
 * from /etc/send2.json): IPUD_MQTT_HOST, _PORT, _USER, _PASS, _CLIENT_ID.
 */
#define _GNU_SOURCE
#include <errno.h>
#include <signal.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <syslog.h>
#include <time.h>
#include <unistd.h>
#include "detfront.h"
#include "ipu_rt.h"
#include "scl_src.h"
#include "yolo.h"

#define MAX_DET     DF_MAX_OBJS

static volatile sig_atomic_t g_stop;

#define lg(...) df_log(NULL, __VA_ARGS__)
#define now_ms df_now_ms

static void on_signal(int sig) { (void)sig; g_stop = 1; }

/* ---------------------------------------------------------------- config */

typedef struct {
    df_cfg fe;                      /* the event front end's settings */
    const char *fw, *model, *save_frame;
    float conf, iou, max_fps;
    int port, max_infer, zero_copy, depth;
} cfg_t;

/* The reported boxes of an inference, as fractions of the frame. */
static int to_objs(const cfg_t *c, const yolo_det *d, int n, float iw, float ih, df_obj *out)
{
    int nr = 0;
    for (int i = 0; i < n; i++) {
        if (!df_reported(&c->fe, d[i].cls)) continue;
        float x0 = d[i].x0 / iw, y0 = d[i].y0 / ih, x1 = d[i].x1 / iw, y1 = d[i].y1 / ih;
        out[nr].cls = d[i].cls;
        out[nr].score = d[i].score;
        out[nr].x0 = x0 < 0 ? 0 : x0; out[nr].y0 = y0 < 0 ? 0 : y0;
        out[nr].x1 = x1 > 1 ? 1 : x1; out[nr].y1 = y1 > 1 ? 1 : y1;
        nr++;
    }
    return nr;
}

/* ---------------------------------------------------------------- IPU helpers */

/* The decoder reads the output tensors in place; they move when the channel
 * is re-created. */
static void bind_heads(yolo_head *h, int nh, const ipu_rt *rt)
{
    for (int k = 0; k < nh; k++) h[k].data = rt->out.tensor[k].data[0];
}

static size_t out_size(const ipu_rt *rt)
{
    size_t n = 0;
    for (unsigned k = 0; k < rt->desc.outCnt; k++) n += rt->desc.outDesc[k].bufSize;
    return n;
}

static void out_copy(const ipu_rt *rt, unsigned char *dst)
{
    for (unsigned k = 0; k < rt->desc.outCnt; k++) {
        memcpy(dst, rt->out.tensor[k].data[0], rt->desc.outDesc[k].bufSize);
        dst += rt->desc.outDesc[k].bufSize;
    }
}

static long out_diff(const ipu_rt *rt, const unsigned char *ref)
{
    long diff = 0;
    if (!ref) return -1;
    for (unsigned k = 0; k < rt->desc.outCnt; k++) {
        const unsigned char *o = rt->out.tensor[k].data[0];
        for (unsigned b = 0; b < rt->desc.outDesc[k].bufSize; b++) diff += ref[b] != o[b];
        ref += rt->desc.outDesc[k].bufSize;
    }
    return diff;
}

/* Invoke on the SCL frame in place: mode 1 hands the IPU plane 0 only (Y and
 * UV contiguous), mode 2 both planes. */
static int invoke_zc(ipu_rt *rt, const scl_frame *fr, int mode)
{
    MI_IPU_Tensor keep = rt->in.tensor[0];
    rt->in.tensor[0].data[0] = fr->y;
    rt->in.tensor[0].phyAddr[0] = fr->phy_y;
    if (mode == 2) { rt->in.tensor[0].data[1] = fr->uv; rt->in.tensor[0].phyAddr[1] = fr->phy_uv; }
    int r = ipu_rt_invoke(rt);
    rt->in.tensor[0] = keep;
    return r;
}

/* ---------------------------------------------------------------- main */

static void usage(const char *a0)
{
    fprintf(stderr,
        "usage: %s -m model.img [-f ipu_firmware.bin] [options]\n"
        "  -f file     IPU firmware for CreateDevice (optional: the Infinity6C runtime never reads it)\n"
        "  -L labels   class names in model order (person,bicycle,car,motorcycle,bus,truck)\n"
        "  -k labels   report only these (" DF_REPORT_DEFAULT "; empty = all)\n"
        "  -c score    threshold (0.4)        -i iou      NMS IoU (0.45)\n"
        "  -r fps      max inferences/s (10; 0 = every frame)\n"
        "  -p port     SCL output port (-1 = highest free, default)\n"
        "  -D n        SCL port user depth; MI keeps n+1 frames of the model's size\n"
        "              (default 1 for a cap of 12/s or less, else 2)\n"
        "  -s path     status JSON (/run/ipud/status.json)  -S path  socket (/run/ipud.sock)\n"
        "  -I ms       status rewrite interval (1000)\n"
        "  -q topic    MQTT base topic (broker from IPUD_MQTT_*)\n"
        "  -H ms       presence hold before OFF (3000)  -M ms  min MQTT detections interval (500)\n"
        "  -O dir      ONVIF event files: dir/ipud_person, ipud_vehicle, ipud_pet while present\n"
        "  -x cmd      run 'cmd LABEL ON|OFF' on each presence change (IPUD_SCORE, IPUD_DRAW)\n"
        "  -Z          zero-copy: feed the SCL buffer to the IPU directly (self-tested first)\n"
        "  -n N        stop after N inferences      -t  print each inference\n"
        "  -o file     save one live NV12 frame (after the 10th inference)\n"
        "  -F          foreground, log to stderr    -v  verbose\n", a0);
}

int main(int argc, char **argv)
{
    static ipu_rt rt;
    scl_src src;
    cfg_t c;
    int opt;

    memset(&c, 0, sizeof c);
    df_defaults(&c.fe, "ipud");
    c.conf = 0.4f; c.iou = 0.45f; c.max_fps = 10; c.port = -1;
    c.fe.status_path = "/run/ipud/status.json"; c.fe.sock_path = "/run/ipud.sock";
    const char *keep = DF_REPORT_DEFAULT;

    while ((opt = getopt(argc, argv, "f:m:L:k:c:i:r:p:D:s:S:I:q:H:M:O:x:Zn:to:Fvh")) != -1) {
        switch (opt) {
        case 'f': c.fw = *optarg ? optarg : NULL; break;
        case 'm': c.model = optarg; break;
        case 'L': df_parse_labels(&c.fe, optarg); break;
        case 'k': keep = optarg; break;
        case 'c': c.conf = strtof(optarg, NULL); break;
        case 'i': c.iou = strtof(optarg, NULL); break;
        case 'r': c.max_fps = strtof(optarg, NULL); break;
        case 'p': c.port = atoi(optarg); break;
        case 'D': c.depth = atoi(optarg) < 1 ? 1 : atoi(optarg); break;
        case 's': c.fe.status_path = optarg; break;
        case 'S': c.fe.sock_path = optarg; break;
        case 'I': c.fe.status_ms = atoi(optarg); break;
        case 'q': c.fe.topic = optarg; break;
        case 'H': c.fe.hold_ms = atoi(optarg); break;
        case 'M': c.fe.mqtt_min_ms = atoi(optarg); break;
        case 'O': c.fe.ev_dir = *optarg ? optarg : NULL; break;
        case 'x': c.fe.hook = *optarg ? optarg : NULL; break;
        case 'Z': c.zero_copy = 1; break;
        case 'n': c.max_infer = atoi(optarg); break;
        case 't': c.fe.print = 1; break;
        case 'o': c.save_frame = optarg; break;
        case 'F': c.fe.foreground = 1; break;
        case 'v': c.fe.verbose = 1; break;
        default: usage(argv[0]); return 2;
        }
    }
    if (!c.model) { usage(argv[0]); return 2; }
    /* Each SCL port frame is the model's input size in MMA (576000 B at
     * 800x480). Depth 1 (two frames) keeps up with a 10/s cap; full rate
     * needs depth 2 (three): with one frame held through Invoke and one
     * queued, depth 1 ran 15/s against 24.7/s (an MC-A85, 2026-11-10). */
    if (!c.depth) c.depth = c.max_fps > 0 && c.max_fps <= 12 ? 1 : 2;
    if (c.fe.status_path && !*c.fe.status_path) c.fe.status_path = NULL;     /* -s '' : no status file */
    if (!c.fe.foreground) openlog("ipud", LOG_PID, LOG_DAEMON);

    signal(SIGINT, on_signal);
    signal(SIGTERM, on_signal);

    if (ipu_rt_open(&rt, c.fw, c.model, 0)) {
        ipu_rt_close(&rt);
        return df_fail(&c.fe, c.fw ? "the IPU refused the firmware or the model (a model built for another SGS release?)"
                                   : "the IPU refused the model (a model built for another SGS release?)");
    }
    const MI_IPU_TensorDesc *in = &rt.desc.inDesc[0];
    unsigned in_h = in->shape[1], in_w = in->shape[2];
    int nh = (int)rt.desc.outCnt;
    yolo_head heads[3];
    if (in->format != 1 || nh < 1 || nh > 3) {
        lg(LOG_ERR, "model: want an NV12 input and 1-3 anchor-based heads (fmt %u, %d outputs)", in->format, nh);
        ipu_rt_close(&rt);
        return df_fail(&c.fe, "the model is not an NV12 YOLO model with 1-3 heads");
    }
    for (int k = 0; k < nh; k++) {
        const MI_IPU_TensorDesc *d = &rt.desc.outDesc[k];
        yolo_head *h = &heads[k];
        memset(h, 0, sizeof *h);
        if (d->dimension != 5) { ipu_rt_close(&rt); return df_fail(&c.fe, "the model's heads are not anchor-based [1,na,H,W,5+nc]"); }
        h->data = rt.out.tensor[k].data[0];
        h->elem = 2;
        h->na = (int)d->shape[1]; h->h = (int)d->shape[2]; h->w = (int)d->shape[3]; h->nch = (int)d->shape[4];
        h->inner = (int)(d->bufSize / (unsigned)(h->na * h->h * h->w * h->elem));
        h->scale = d->scalar; h->zp = d->zeroPnt;
        h->stride = (int)in_w / h->w;
        int lvl = h->stride == 8 ? 0 : h->stride == 16 ? 1 : 2;
        memcpy(h->anchors, yolo_v5_default_anchors[lvl], sizeof h->anchors);
        if (h->inner < h->nch || h->nch - 5 > DF_MAX_CLASSES) { ipu_rt_close(&rt); return df_fail(&c.fe, "the model's head geometry is not supported"); }
    }
    for (int k = c.fe.nlabels; k < heads[0].nch - 5; k++) snprintf(c.fe.labels[k], sizeof c.fe.labels[0], "c%d", k);
    if (c.fe.nlabels < heads[0].nch - 5) c.fe.nlabels = heads[0].nch - 5;
    if (keep && *keep) df_parse_keep(&c.fe, keep);
    lg(LOG_INFO, "model %s: %ux%u NV12 in, %d heads, %d classes, variable buffer %u B; IPU firmware %s",
       c.model, in_w, in_h, nh, heads[0].nch - 5, rt.dynbuf, c.fw ? c.fw : "none");
    lg(LOG_DEBUG, "input tensor va %p/%p pa 0x%llx/0x%llx", rt.in.tensor[0].data[0], rt.in.tensor[0].data[1],
       rt.in.tensor[0].phyAddr[0], rt.in.tensor[0].phyAddr[1]);

    if (scl_src_load(&src)) { ipu_rt_close(&rt); return df_fail(&c.fe, "the MI SCL library could not be loaded"); }
    df_t *fe = df_open(&c.fe);
    if (!fe) { ipu_rt_close(&rt); return df_fail(&c.fe, "out of memory"); }

    const char *fatal = NULL;
    yolo_params yp = { c.conf, c.iou, 0, 0 };
    yolo_det det[MAX_DET];
    df_obj rep[MAX_DET];
    double next_due = 0, retry_at = 0;
    int port = -1, timeouts = 0, zc = 0, zc_tested = 0;
    long n_infer = 0, n_frames = 0, n_drop = 0;
    double t_inv = 0, t_dec = 0, t_win = now_ms();
    long win_n = 0;
    float fps = 0, inv_ms = 0, dec_ms = 0;

    while (!g_stop) {
        double now = now_ms();
        df_service(fe, now);

        if (port < 0) {
            if (now < retry_at) { usleep(200000); continue; }
            port = scl_src_open(&src, c.port, in_w, in_h, (unsigned)c.depth);
            if (port < 0) { retry_at = now + 3000; continue; }
            lg(LOG_INFO, "frames from SCL port %d, %ux%u NV12", port, in_w, in_h);
            timeouts = 0;
        }

        scl_frame fr;
        int r = scl_src_get(&src, &fr, 1000);
        if (r && g_stop) break;
        if (r) {
            if (r < 0 || ++timeouts >= 5) {
                lg(LOG_WARNING, "SCL port %d stopped delivering (raptor restart?); reopening", port);
                scl_src_close(&src);
                port = -1;
                retry_at = now_ms() + 2000;
            }
            continue;
        }
        timeouts = 0;
        n_frames++;
        /* A running deadline, not "too soon since the last one": with frames
         * every 40 ms the latter takes every third frame for a 10/s cap
         * (8.3/s); the deadline alternates two and three and averages 10. */
        if (c.max_fps > 0) {
            double period = 1000.0 / c.max_fps;
            if (now < next_due - 5) {
                scl_src_put(&src, &fr);
                n_drop++;
                continue;
            }
            next_due = next_due + period > now - period ? next_due + period : now + period;
        }

        if (c.save_frame && n_infer == 10) {
            FILE *f = fopen(c.save_frame, "wb");
            if (f) {
                for (unsigned y = 0; y < in_h; y++) fwrite(fr.y + (size_t)y * fr.stride_y, 1, in_w, f);
                for (unsigned y = 0; y < in_h / 2; y++) fwrite(fr.uv + (size_t)y * fr.stride_uv, 1, in_w, f);
                fclose(f);
                lg(LOG_INFO, "saved frame %ld to %s", n_infer, c.save_frame);
            }
        }

        /* Zero-copy needs a packed frame. On the first frame run both paths and
         * keep zero-copy only if the outputs are byte-identical. */
        int packed = fr.stride_y == in_w && fr.stride_uv == in_w;
        int contig = packed && fr.uv == fr.y + (size_t)in_w * in_h &&
                     fr.phy_uv == fr.phy_y + (unsigned long long)in_w * in_h;
        double t0 = now_ms();
        if (c.zero_copy && packed && !zc_tested) {
            /* mode 1: plane 0 only, the frame's Y and UV contiguous (the model's
             * input tensor is one plane: data[1] is NULL); mode 2: both planes */
            zc_tested = 1;
            size_t tot = out_size(&rt);
            unsigned char *ref = malloc(tot);
            ipu_rt_load_nv12(&rt, fr.y, in_w, in_h, 0);   /* fr is packed: plain copy */
            int r0 = ipu_rt_invoke(&rt);
            if (ref) out_copy(&rt, ref);
            for (int mode = 1; mode <= 3 && ref && !r0 && !zc; mode++) {
                if (mode == 1 && !contig) continue;
                int r2;
                if (mode == 3) {                      /* control: the copy path again */
                    ipu_rt_load_nv12(&rt, fr.y, in_w, in_h, 0);
                    r2 = ipu_rt_invoke(&rt);
                } else {
                    r2 = invoke_zc(&rt, &fr, mode);
                }
                long diff = out_diff(&rt, ref);
                lg(LOG_INFO, "zero-copy self-test mode %d (%s): Invoke=%d, %ld of %zu output bytes differ",
                   mode, mode == 1 ? "plane 0" : mode == 2 ? "two planes" : "copy control", r2, diff, tot);
                if (!r2 && !diff && mode < 3) zc = mode;
            }
            /* MI allocates the input buffer with the channel and holds it until
             * the channel goes (PutInputTensors keeps it). Zero copy never uses
             * it: re-create the channel without one, and check the new channel
             * on this same frame before trusting it. */
            if (zc) {
                long diff = -1;
                int r2 = ipu_rt_rechannel(&rt, 0);
                if (!r2) {
                    bind_heads(heads, nh, &rt);
                    if (!(r2 = invoke_zc(&rt, &fr, zc))) diff = out_diff(&rt, ref);
                }
                lg(LOG_INFO, "zero-copy self-test without an input buffer: Invoke=%d, %ld of %zu output bytes differ",
                   r2, diff, tot);
                if (!r2 && !diff) {
                    lg(LOG_INFO, "input buffer dropped (%u B of MMA)", rt.desc.inDesc[0].bufSize);
                } else if (ipu_rt_rechannel(&rt, 1)) {
                    fatal = "the IPU channel could not be re-created";
                } else {
                    bind_heads(heads, nh, &rt);
                }
            }
            free(ref);
            if (fatal) { scl_src_put(&src, &fr); break; }
            lg(LOG_INFO, "input path: %s", zc ? (zc == 1 ? "zero-copy, plane 0" : "zero-copy, two planes") : "copy");
        }
        if (zc && !(packed && (zc == 2 || contig))) {
            /* the port's layout changed under us: back to the copy path for good */
            zc = 0;
            lg(LOG_WARNING, "frame not packed (stride %u/%u); input path: copy", fr.stride_y, fr.stride_uv);
            if (!rt.in_depth) {
                if (ipu_rt_rechannel(&rt, 1)) {
                    fatal = "the IPU channel could not be re-created";
                    scl_src_put(&src, &fr);
                    break;
                }
                bind_heads(heads, nh, &rt);
            }
        }
        if (zc) {
            r = invoke_zc(&rt, &fr, zc);
            scl_src_put(&src, &fr);
        } else {
            /* the frame rows may be padded: copy row by row via a packed view */
            if (packed) {
                ipu_rt_load_nv12(&rt, fr.y, in_w, in_h, 0);
            } else {
                unsigned char *dst = rt.in.tensor[0].data[0];
                for (unsigned y = 0; y < in_h; y++) memcpy(dst + (size_t)y * in_w, fr.y + (size_t)y * fr.stride_y, in_w);
                dst += (size_t)in_w * in_h;
                for (unsigned y = 0; y < in_h / 2; y++) memcpy(dst + (size_t)y * in_w, fr.uv + (size_t)y * fr.stride_uv, in_w);
            }
            scl_src_put(&src, &fr);
            r = ipu_rt_invoke(&rt);
        }
        double t1 = now_ms();
        if (r) { lg(LOG_ERR, "Invoke = %d", r); usleep(100000); continue; }
        int n = yolo_v5_decode(heads, nh, &yp, det, MAX_DET);
        double t2 = now_ms();
        n_infer++; win_n++;
        t_inv += t1 - t0; t_dec += t2 - t1;

        if (t2 - t_win >= 2000) {
            fps = (float)(win_n * 1000.0 / (t2 - t_win));
            inv_ms = (float)(t_inv / win_n); dec_ms = (float)(t_dec / win_n);
            win_n = 0; t_inv = t_dec = 0; t_win = t2;
        }

        int nr = to_objs(&c, det, n < 0 ? 0 : n, (float)in_w, (float)in_h, rep);
        df_update(fe, t2, rep, nr, fr.pts, t2 - t0);

        if (df_status_due(fe, t2)) {
            char m[512];
            snprintf(m, sizeof m,
                     "\"model\":\"%s\",\"input\":[%u,%u],\"port\":%d,"
                     "\"zero_copy\":%s,\"fps\":%.1f,\"invoke_ms\":%.1f,\"decode_ms\":%.2f,"
                     "\"inferences\":%ld,\"frames\":%ld,\"skipped\":%ld",
                     c.model, in_w, in_h, port, zc ? "true" : "false", (double)fps,
                     (double)inv_ms, (double)dec_ms, n_infer, n_frames, n_drop);
            df_status(fe, m);
            lg(LOG_DEBUG, "fps %.1f invoke %.1f ms decode %.2f ms objects %d", (double)fps, (double)inv_ms, (double)dec_ms, nr);
        }
        if (c.max_infer && n_infer >= c.max_infer) break;
    }

    lg(LOG_INFO, "stopping after %ld inferences", n_infer);
    df_close(fe);
    if (port >= 0) scl_src_close(&src);
    ipu_rt_close(&rt);
    return fatal ? df_fail(&c.fe, fatal) : 0;
}
