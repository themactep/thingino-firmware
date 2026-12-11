/* detfront.h - the event front end of on-camera detection, shared by ipud
 * (SigmaStar IPU) and detectd (raptor's rvd on Ingenic).
 *
 * A detector hands it the objects of each inference; it keeps a presence
 * state per class (with a hold, so a missed frame does not flap) and feeds:
 *   status  a JSON file rewritten at most every status_ms (the WebUI reads it)
 *   socket  a UNIX stream socket: one JSON line per inference to every client
 *   mqtt    <topic>/status online/offline, <topic>/<label> ON/OFF on presence
 *           change (retained), <topic>/detections JSON while objects are present
 *   onvif   (ev_dir) one file per object group while present, for
 *           onvif_notify_server's events (ipud-onvif maps them to topics)
 *   hook    "hook <label> ON|OFF" on each presence change (ipud-frigate)
 * Boxes are fractions of the full frame, [x0,y0,x1,y1].
 *
 * The MQTT broker comes from the environment: IPUD_MQTT_HOST, _PORT, _USER,
 * _PASS, _CLIENT_ID; the hook gets IPUD_SCORE and IPUD_DRAW. The names are
 * ipud's, kept so the publishers and the entities they made stay the same on
 * every platform. */
#ifndef DETFRONT_H
#define DETFRONT_H

#define DF_MAX_CLASSES 80
#define DF_MAX_OBJS    64
#define DF_LABEL_LEN   24

/* The objects of one inference as JSON: the longest object (a label of
 * DF_LABEL_LEN - 1 characters, score and box at 1.0, which is their longest:
 * they are written clamped to 0-1) and the room DF_MAX_OBJS of them take. */
#define DF_OBJ_JSON_MAX \
    (sizeof ",{\"label\":\"\",\"score\":0.000,\"box\":[0.0000,0.0000,0.0000,0.0000]}" - 1 + DF_LABEL_LEN - 1)
#define DF_OBJS_JSON_MAX (DF_MAX_OBJS * DF_OBJ_JSON_MAX + sizeof "[]")

/* The classes reported without -k: the report key's default. */
#define DF_REPORT_DEFAULT "person,car"

typedef struct {
    int cls;                    /* index into the labels */
    float score;                /* 0-1 */
    float x0, y0, x1, y1;       /* fractions of the frame */
} df_obj;

typedef struct {
    const char *ident;          /* syslog ident and the default MQTT client id's prefix */
    const char *status_path;    /* NULL: no status file */
    const char *sock_path;      /* NULL: no socket */
    const char *topic;          /* NULL: no MQTT */
    const char *ev_dir;         /* NULL: no ONVIF event files */
    const char *hook;           /* NULL: no presence hook */
    char labels[DF_MAX_CLASSES][DF_LABEL_LEN];
    int nlabels;
    unsigned char keep[DF_MAX_CLASSES]; /* reported classes, when keep_some */
    int keep_some;
    int hold_ms, mqtt_min_ms, status_ms;
    int print;                  /* each inference's line to stdout */
    int foreground, verbose;    /* log to stderr; debug lines */
} df_cfg;

struct df_state;
typedef struct df_state df_t;

/* The defaults (hold 3000 ms, MQTT every 500 ms, status every 1000 ms,
 * labels person,bicycle,car,motorcycle,bus,truck). */
void df_defaults(df_cfg *c, const char *ident);
void df_parse_labels(df_cfg *c, const char *s);
/* The classes to report. A name the model does not have is skipped with a
 * warning (the setting outlives a model swap); none matching reports all. */
void df_parse_keep(df_cfg *c, const char *s);
int df_reported(const df_cfg *c, int cls);

void df_log(const df_cfg *c, int pri, const char *fmt, ...);
double df_now_ms(void);

/* A start-up failure, said where the web UI looks; returns 1. */
int df_fail(const df_cfg *c, const char *reason);

df_t *df_open(df_cfg *c);
/* Call often (each loop): keeps MQTT connected. */
void df_service(df_t *f, double now);
/* One inference: objs are the reported ones (n of them), pts the frame's
 * time stamp, ms what the inference took. An object whose class is not one
 * of the labels is left out. */
void df_update(df_t *f, double now, const df_obj *objs, int n, unsigned long long pts, double ms);
/* 1 when the status file is due; then df_status() with the detector's own
 * members (a JSON fragment without braces, "" for none). */
int df_status_due(df_t *f, double now);
void df_status(df_t *f, const char *members);
int df_mqtt_up(const df_t *f);
long df_count(const df_t *f);
/* Every class OFF, the event files gone, "offline", the socket closed. */
void df_close(df_t *f);

#endif
