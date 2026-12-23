/* detfront.c - the event front end of on-camera detection (detfront.h).
 * Taken out of ipud.c so that ipud (SigmaStar) and detectd (Ingenic) publish
 * the same way: the code below is ipud's, with the class limit raised from 16
 * to 80 for the COCO models rvd runs. */
#define _GNU_SOURCE
#include <dlfcn.h>
#include <errno.h>
#include <fcntl.h>
#include <signal.h>
#include <stdarg.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <syslog.h>
#include <time.h>
#include <unistd.h>
#include <sys/socket.h>
#include <sys/stat.h>
#include <sys/types.h>
#include <sys/un.h>
#include "detfront.h"

#define MAX_CLIENTS 4

/* ---------------------------------------------------------------- config, log */

static const df_cfg *g_logcfg;

void df_log(const df_cfg *c, int pri, const char *fmt, ...)
{
    va_list ap;
    if (!c) c = g_logcfg;
    if (pri == LOG_DEBUG && !(c && c->verbose)) return;
    va_start(ap, fmt);
    if (c && c->foreground) { vfprintf(stderr, fmt, ap); fputc('\n', stderr); }
    else vsyslog(pri, fmt, ap);
    va_end(ap);
}

double df_now_ms(void)
{
    struct timespec t;
    clock_gettime(CLOCK_MONOTONIC, &t);
    return t.tv_sec * 1e3 + t.tv_nsec / 1e6;
}

/* The labels come from the user's model: one too long is cut, and a quote,
 * backslash or control character (which the JSON lines and the MQTT topics
 * cannot carry as they are) becomes '_'; either is said, since the label is
 * then not the model's own name for the class. */
void df_parse_labels(df_cfg *c, const char *s)
{
    c->nlabels = 0;
    while (*s && c->nlabels < DF_MAX_CLASSES) {
        size_t n = strcspn(s, ",");
        char *l = c->labels[c->nlabels++];
        int bad = 0;
        snprintf(l, sizeof c->labels[0], "%.*s", (int)n, s);
        if (n >= sizeof c->labels[0])
            df_log(c, LOG_WARNING, "label '%.*s' cut to '%s' (%d characters at most)",
                   (int)n, s, l, DF_LABEL_LEN - 1);
        for (char *p = l; *p; p++)
            if (*p == '"' || *p == '\\' || (unsigned char)*p < 0x20) { *p = '_'; bad = 1; }
        if (bad)
            df_log(c, LOG_WARNING, "label '%.*s' has characters JSON cannot carry; now '%s'", (int)n, s, l);
        s += n + (s[n] == ',');
    }
}

void df_defaults(df_cfg *c, const char *ident)
{
    memset(c, 0, sizeof *c);
    c->ident = ident;
    c->hold_ms = 3000;
    c->mqtt_min_ms = 500;
    c->status_ms = 1000;
    df_parse_labels(c, "person,bicycle,car,motorcycle,bus,truck");
    g_logcfg = c;
}

static int label_index(const df_cfg *c, const char *name)
{
    for (int i = 0; i < c->nlabels; i++) if (!strcmp(c->labels[i], name)) return i;
    return -1;
}

void df_parse_keep(df_cfg *c, const char *s)
{
    int matched = 0;
    memset(c->keep, 0, sizeof c->keep);
    c->keep_some = 0;
    while (*s) {
        char name[DF_LABEL_LEN];
        size_t n = strcspn(s, ",");
        snprintf(name, sizeof name, "%.*s", (int)n, s);
        int k = label_index(c, name);
        /* a model with one class for all vehicles names it "vehicle" */
        if (k < 0 && !strcmp(name, "car")) k = label_index(c, "vehicle");
        if (k < 0) {
            if (*name) df_log(c, LOG_WARNING, "report: the model has no class '%s'; skipped", name);
        } else {
            c->keep[k] = 1;
            matched++;
        }
        s += n + (s[n] == ',');
    }
    if (matched) c->keep_some = 1;
    else df_log(c, LOG_WARNING, "report: no listed class is in this model; reporting every class");
}

int df_reported(const df_cfg *c, int cls)
{
    return cls >= 0 && cls < c->nlabels && (!c->keep_some || c->keep[cls]);
}

static void write_status(const char *path, const char *json)
{
    char tmp[256];
    snprintf(tmp, sizeof tmp, "%s.tmp", path);
    FILE *f = fopen(tmp, "w");
    if (!f) return;
    fputs(json, f);
    fclose(f);
    rename(tmp, path);
}

int df_fail(const df_cfg *c, const char *reason)
{
    char st[512];
    df_log(c, LOG_ERR, "%s", reason);
    if (c->status_path) {
        snprintf(st, sizeof st, "{\"running\":false,\"reason\":\"%s\"}\n", reason);
        write_status(c->status_path, st);
    }
    return 1;
}

/* ---------------------------------------------------------------- mqtt (dlopen libmosquitto) */

typedef struct {
    void *h, *m;
    int (*lib_init)(void);
    void *(*new_)(const char *, int, void *);
    int (*pw)(void *, const char *, const char *);
    int (*will)(void *, const char *, int, const void *, int, int);
    int (*connect)(void *, const char *, int, int);
    int (*reconnect)(void *);
    int (*publish)(void *, int *, const char *, int, const void *, int, int);
    int (*loop)(void *, int, int);
    const char *host;
    int port, up;
    double next_try;
    char topic[128];
} mqtt_t;

static int mqtt_init(mqtt_t *q, const df_cfg *c)
{
    memset(q, 0, sizeof q[0]);
    q->host = getenv("IPUD_MQTT_HOST");
    if (!c->topic || !*c->topic || !q->host || !*q->host) return 0;
    q->port = getenv("IPUD_MQTT_PORT") ? atoi(getenv("IPUD_MQTT_PORT")) : 1883;
    snprintf(q->topic, sizeof q->topic, "%s", c->topic);
    if (!(q->h = dlopen("libmosquitto.so.1", RTLD_NOW))) {
        df_log(c, LOG_WARNING, "mqtt: %s; MQTT off", dlerror());
        return 0;
    }
#define MQ(f, s) if (!(*(void **)&q->f = dlsym(q->h, s))) { df_log(c, LOG_WARNING, "mqtt: no %s", s); return 0; }
    MQ(lib_init, "mosquitto_lib_init"); MQ(new_, "mosquitto_new");
    MQ(pw, "mosquitto_username_pw_set"); MQ(will, "mosquitto_will_set");
    MQ(connect, "mosquitto_connect"); MQ(reconnect, "mosquitto_reconnect");
    MQ(publish, "mosquitto_publish"); MQ(loop, "mosquitto_loop");
#undef MQ
    q->lib_init();
    const char *id = getenv("IPUD_MQTT_CLIENT_ID");
    char idbuf[64];
    if (!id || !*id) {
        char hn[40] = "cam";
        gethostname(hn, sizeof hn - 1);
        snprintf(idbuf, sizeof idbuf, "%s-%s", c->ident ? c->ident : "detect", hn);
        id = idbuf;
    }
    if (!(q->m = q->new_(id, 1, NULL))) { df_log(c, LOG_WARNING, "mqtt: mosquitto_new failed"); return 0; }
    const char *u = getenv("IPUD_MQTT_USER"), *p = getenv("IPUD_MQTT_PASS");
    if (u && *u) q->pw(q->m, u, p && *p ? p : NULL);
    char t[160];
    snprintf(t, sizeof t, "%s/status", q->topic);
    q->will(q->m, t, 7, "offline", 1, 1);
    return 1;
}

static void mqtt_pub(mqtt_t *q, const char *sub, const char *payload, int retain)
{
    char t[192];
    if (!q->up) return;
    snprintf(t, sizeof t, "%s/%s", q->topic, sub);
    if (q->publish(q->m, NULL, t, (int)strlen(payload), payload, 0, retain)) q->up = 0;
}

/* 1 when it has just (re)connected: the caller then republishes its state,
 * which may differ from what a previous run left retained */
static int mqtt_service(mqtt_t *q, const df_cfg *c, double now)
{
    int fresh = 0;
    if (!q->m) return 0;
    if (!q->up) {
        if (now < q->next_try) return 0;
        int first = q->next_try == 0;
        int r = first ? q->connect(q->m, q->host, q->port, 30) : q->reconnect(q->m);
        q->next_try = now + 15000;
        if (r) { df_log(c, LOG_DEBUG, "mqtt: connect %s:%d = %d", q->host, q->port, r); return 0; }
        q->up = fresh = 1;
        df_log(c, LOG_INFO, "mqtt: connected to %s:%d, topic %s", q->host, q->port, q->topic);
        mqtt_pub(q, "status", "online", 1);
    }
    if (q->loop(q->m, 0, 1)) q->up = 0;
    return fresh;
}

/* ---------------------------------------------------------------- socket */

typedef struct { int lfd, cfd[MAX_CLIENTS]; } sock_t;

static int sock_init(sock_t *s, const df_cfg *c)
{
    struct sockaddr_un a;
    s->lfd = -1;
    for (int i = 0; i < MAX_CLIENTS; i++) s->cfd[i] = -1;
    if (!c->sock_path || !*c->sock_path) return 0;
    unlink(c->sock_path);
    if ((s->lfd = socket(AF_UNIX, SOCK_STREAM | SOCK_NONBLOCK | SOCK_CLOEXEC, 0)) < 0) return -1;
    memset(&a, 0, sizeof a);
    a.sun_family = AF_UNIX;
    snprintf(a.sun_path, sizeof a.sun_path, "%s", c->sock_path);
    if (bind(s->lfd, (struct sockaddr *)&a, sizeof a) || listen(s->lfd, MAX_CLIENTS)) {
        df_log(c, LOG_WARNING, "socket %s: %s", c->sock_path, strerror(errno));
        close(s->lfd);
        s->lfd = -1;
        return -1;
    }
    return 0;
}

static void sock_send(sock_t *s, const char *line, size_t n)
{
    if (s->lfd < 0) return;
    int c;
    while ((c = accept4(s->lfd, NULL, NULL, SOCK_NONBLOCK | SOCK_CLOEXEC)) >= 0) {
        int i;
        for (i = 0; i < MAX_CLIENTS && s->cfd[i] >= 0; i++) ;
        if (i == MAX_CLIENTS) close(c); else s->cfd[i] = c;
    }
    for (int i = 0; i < MAX_CLIENTS; i++)
        if (s->cfd[i] >= 0 && send(s->cfd[i], line, n, MSG_NOSIGNAL) != (ssize_t)n) {
            close(s->cfd[i]);          /* gone, or too slow to keep up: drop it */
            s->cfd[i] = -1;
        }
}

/* ---------------------------------------------------------------- ONVIF event files */

/* ev_dir: one file per object group in it (/run/motion, which
 * onvif_notify_server watches), there while any reported class of the group
 * is present. The server raises an event when a file appears and clears it
 * when it goes; ipud-onvif maps each file to a topic in /etc/onvif.json. The
 * file is created empty and never written: a write would send the event
 * again. */
static const struct { const char *file, *members; } GROUPS[] = {
    { "ipud_person",  "person" },
    { "ipud_vehicle", "bicycle,car,motorcycle,bus,truck,vehicle" },
    { "ipud_pet",     "cat,dog" },
};
#define NGROUPS (int)(sizeof GROUPS / sizeof GROUPS[0])

typedef struct {
    const char *dir;
    unsigned char member[NGROUPS][DF_MAX_CLASSES];
    int on[NGROUPS];
} evfiles_t;

static int in_list(const char *list, const char *name)
{
    size_t n = strlen(name);
    for (const char *p = list; *p; p += strcspn(p, ",") + (p[strcspn(p, ",")] == ',')) {
        if (strcspn(p, ",") == n && !strncmp(p, name, n)) return 1;
    }
    return 0;
}

static void evfile_set(const df_cfg *c, const evfiles_t *e, int g, int on)
{
    char path[256];
    snprintf(path, sizeof path, "%s/%s", e->dir, GROUPS[g].file);
    if (on) {
        int fd = open(path, O_WRONLY | O_CREAT | O_EXCL | O_CLOEXEC, 0644);
        if (fd >= 0) close(fd);
        else if (errno != EEXIST) df_log(c, LOG_WARNING, "event file %s: %s", path, strerror(errno));
    } else if (unlink(path) && errno != ENOENT) {
        df_log(c, LOG_WARNING, "event file %s: %s", path, strerror(errno));
    }
}

static void evfiles_init(evfiles_t *e, const df_cfg *c)
{
    memset(e, 0, sizeof *e);
    e->dir = c->ev_dir && *c->ev_dir ? c->ev_dir : NULL;
    if (!e->dir) return;
    mkdir(e->dir, 0755);
    for (int g = 0; g < NGROUPS; g++) {
        for (int k = 0; k < c->nlabels; k++)
            e->member[g][k] = (unsigned char)in_list(GROUPS[g].members, c->labels[k]);
        evfile_set(c, e, g, 0);             /* a crash may have left one behind */
    }
}

static void evfiles_update(evfiles_t *e, const df_cfg *c, const int *present)
{
    if (!e->dir) return;
    for (int g = 0; g < NGROUPS; g++) {
        int on = 0;
        for (int k = 0; k < c->nlabels && !on; k++) on = present[k] && e->member[g][k];
        if (on != e->on[g]) {
            e->on[g] = on;
            evfile_set(c, e, g, on);
            df_log(c, LOG_INFO, "ONVIF %s %s", GROUPS[g].file + 5, on ? "ON" : "OFF");
        }
    }
}

static void evfiles_clear(evfiles_t *e, const df_cfg *c)
{
    if (!e->dir) return;
    for (int g = 0; g < NGROUPS; g++) evfile_set(c, e, g, 0);
}

/* ---------------------------------------------------------------- presence hook */

/* hook: run "hook <label> ON|OFF" on each presence change of a reported
 * class, in the background, with IPUD_SCORE (the best score of the class in
 * this inference, 0-1) and IPUD_DRAW (Frigate's manual-event draw object:
 * {"boxes":[{"box":[x,y,w,h],"score":<percent>}]}, fractions of the frame)
 * in its environment. ipud-frigate opens and ends a Frigate event with it. */
static void run_hook(const df_cfg *c, const char *label, int on, const df_obj *d, int n, int cls)
{
    char score[32], draw[1024];
    float best = 0;
    size_t o = (size_t)snprintf(draw, sizeof draw, "{\"boxes\":[");
    int first = 1;
    for (int i = 0; i < n && on; i++) {
        if (d[i].cls != cls) continue;
        if (d[i].score > best) best = d[i].score;
        if (o < sizeof draw)
            o += (size_t)snprintf(draw + o, sizeof draw - o, "%s{\"box\":[%.4f,%.4f,%.4f,%.4f],\"score\":%d}",
                                  first ? "" : ",", (double)d[i].x0, (double)d[i].y0,
                                  (double)(d[i].x1 - d[i].x0), (double)(d[i].y1 - d[i].y0),
                                  (int)(d[i].score * 100 + 0.5f));
        first = 0;
    }
    if (o + 3 >= sizeof draw) {                     /* too many: none */
        df_log(c, LOG_WARNING, "hook %s %s: the boxes do not fit IPUD_DRAW's %zu bytes; sent without boxes",
               label, on ? "ON" : "OFF", sizeof draw);
        o = (size_t)snprintf(draw, sizeof draw, "{\"boxes\":[");
    }
    snprintf(draw + o, sizeof draw - o, "]}");
    snprintf(score, sizeof score, "%.3f", (double)best);

    pid_t p = fork();
    if (p == 0) {
        setenv("IPUD_SCORE", score, 1);
        setenv("IPUD_DRAW", draw, 1);
        execl(c->hook, c->hook, label, on ? "ON" : "OFF", (char *)NULL);
        _exit(127);
    }
    if (p < 0) df_log(c, LOG_WARNING, "hook %s: fork: %s", c->hook, strerror(errno));
}

/* ---------------------------------------------------------------- the front end */

struct df_state {
    df_cfg *c;
    sock_t sk;
    mqtt_t mq;
    evfiles_t ev;
    double seen[DF_MAX_CLASSES], last_mqtt, last_status;
    int present[DF_MAX_CLASSES], mq_had, mq_resync;
    long n;
    /* the line: {"n":..,"pts":..,"ms":..,"objects":<objs>}\n */
    char line[DF_OBJS_JSON_MAX + 128], objs[DF_OBJS_JSON_MAX];
    size_t ol;
};

/* 0-1, and 0 for NaN: the room DF_OBJ_JSON_MAX allows */
static double unit(float v)
{
    return v > 0 ? (v < 1 ? (double)v : 1.0) : 0.0;
}

/* The objects as a JSON array in b (cap bytes), its length returned. It holds
 * DF_MAX_OBJS objects when cap is DF_OBJS_JSON_MAX; with less room it ends
 * the array after the last object that fits, so it is always valid JSON. */
static size_t objects_json(char *b, size_t cap, const df_cfg *c, const df_obj *d, int n)
{
    char one[DF_OBJ_JSON_MAX + 1];
    size_t o = 1;
    if (cap < sizeof "[]") {
        if (cap) b[0] = 0;
        return 0;
    }
    b[0] = '[';
    for (int i = 0; i < n; i++) {
        if (d[i].cls < 0 || d[i].cls >= c->nlabels) continue;
        int l = snprintf(one, sizeof one, "%s{\"label\":\"%s\",\"score\":%.3f,\"box\":[%.4f,%.4f,%.4f,%.4f]}",
                         o > 1 ? "," : "", c->labels[d[i].cls], unit(d[i].score),
                         unit(d[i].x0), unit(d[i].y0), unit(d[i].x1), unit(d[i].y1));
        if (l < 0 || (size_t)l >= sizeof one || o + (size_t)l + sizeof "]" > cap) break;
        memcpy(b + o, one, (size_t)l);
        o += (size_t)l;
    }
    b[o++] = ']';
    b[o] = 0;
    return o;
}

df_t *df_open(df_cfg *c)
{
    df_t *f = calloc(1, sizeof *f);
    if (!f) return NULL;
    f->c = c;
    g_logcfg = c;
    if (c->status_path && !*c->status_path) c->status_path = NULL;
    if (c->status_path) {
        char dir[200];
        snprintf(dir, sizeof dir, "%s", c->status_path);
        char *sl = strrchr(dir, '/');
        if (sl) { *sl = 0; mkdir(dir, 0755); }
    }
    signal(SIGPIPE, SIG_IGN);
    signal(SIGCHLD, SIG_IGN);           /* hook runs reap themselves */
    sock_init(&f->sk, c);
    mqtt_init(&f->mq, c);
    evfiles_init(&f->ev, c);
    f->ol = (size_t)snprintf(f->objs, sizeof f->objs, "[]");
    return f;
}

void df_service(df_t *f, double now)
{
    if (mqtt_service(&f->mq, f->c, now)) f->mq_resync = 1;
}

void df_update(df_t *f, double now, const df_obj *rep, int nr, unsigned long long pts, double ms)
{
    const df_cfg *c = f->c;
    f->n++;
    f->ol = objects_json(f->objs, sizeof f->objs, c, rep, nr);
    int ll = snprintf(f->line, sizeof f->line, "{\"n\":%ld,\"pts\":%llu,\"ms\":%.1f,\"objects\":%.*s}\n",
                      f->n, pts, ms, (int)f->ol, f->objs);
    if (ll > 0 && (size_t)ll < sizeof f->line) sock_send(&f->sk, f->line, (size_t)ll);
    if (c->print) fputs(f->line, stdout), fflush(stdout);

    /* presence per label, with a hold so a missed frame does not flap */
    for (int i = 0; i < nr; i++)
        if (rep[i].cls >= 0 && rep[i].cls < c->nlabels) f->seen[rep[i].cls] = now;
    for (int k = 0; k < c->nlabels; k++) {
        int on = f->seen[k] > 0 && now - f->seen[k] < c->hold_ms;
        if (on != f->present[k]) {
            f->present[k] = on;
            df_log(c, LOG_INFO, "%s %s", c->labels[k], on ? "ON" : "OFF");
            mqtt_pub(&f->mq, c->labels[k], on ? "ON" : "OFF", 1);
            if (c->hook) run_hook(c, c->labels[k], on, rep, nr, k);
        }
    }
    evfiles_update(&f->ev, c, f->present);
    /* after a (re)connect: every reported class's state, retained, over
     * what an earlier run left; and one detections line on the next
     * empty frame, so a consumer's count is right too */
    if (f->mq_resync && f->mq.up) {
        for (int k = 0; k < c->nlabels; k++)
            if (df_reported(c, k)) mqtt_pub(&f->mq, c->labels[k], f->present[k] ? "ON" : "OFF", 1);
        f->mq_had = 1;
        f->mq_resync = 0;
    }
    /* while objects are present at most every mqtt_min_ms, and one line
     * with no objects once they are gone, so a consumer's count drops */
    if ((nr && now - f->last_mqtt >= c->mqtt_min_ms) || (!nr && f->mq_had)) {
        f->last_mqtt = now;
        f->mq_had = nr > 0;
        if (ll > 0 && (size_t)ll < sizeof f->line) {
            f->line[ll - 1] = 0;
            mqtt_pub(&f->mq, "detections", f->line, 0);
        }
    }
}

int df_status_due(df_t *f, double now)
{
    if (!f->c->status_path || now - f->last_status < f->c->status_ms) return 0;
    f->last_status = now;
    return 1;
}

void df_status(df_t *f, const char *members)
{
    char st[DF_OBJS_JSON_MAX + 1024];   /* the detector's members: ipud's take up to 511 */
    if (!f->c->status_path) return;
    int l = snprintf(st, sizeof st, "{\"running\":true,\"time\":%ld,%s%s\"mqtt\":%s,\"objects\":%.*s}\n",
                     (long)time(NULL), members ? members : "", members && *members ? "," : "",
                     f->mq.up ? "true" : "false", (int)f->ol, f->objs);
    if (l > 0 && (size_t)l < sizeof st) write_status(f->c->status_path, st);
    else df_log(f->c, LOG_WARNING, "status: %d bytes do not fit; not written", l);
}

int df_mqtt_up(const df_t *f) { return f->mq.up; }
long df_count(const df_t *f) { return f->n; }

void df_close(df_t *f)
{
    const df_cfg *c = f->c;
    if (c->status_path) write_status(c->status_path, "{\"running\":false}\n");
    evfiles_clear(&f->ev, c);
    for (int k = 0; k < c->nlabels; k++)
        if (f->present[k]) {
            mqtt_pub(&f->mq, c->labels[k], "OFF", 1);
            if (c->hook) run_hook(c, c->labels[k], 0, NULL, 0, k);
        }
    mqtt_pub(&f->mq, "status", "offline", 1);
    if (f->mq.up) f->mq.loop(f->mq.m, 100, 1);
    if (f->sk.lfd >= 0) {
        for (int i = 0; i < MAX_CLIENTS; i++) if (f->sk.cfd[i] >= 0) close(f->sk.cfd[i]);
        close(f->sk.lfd);
        unlink(c->sock_path);
    }
    free(f);
}
