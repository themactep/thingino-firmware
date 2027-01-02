/*
 * The state keeper: one process that keeps what the web pages show in
 * /run/agent/state.json, so that a page load reads one file and starts nothing.
 *
 * The file holds JSON answers by name:
 *   - of `agentctl collect`, named by the API path they answer. The streamer's
 *     adapter decides which, and `agentctl watched` says what to compare for
 *     changes made behind agentctl's back (see watch_line());
 *   - of each program in /usr/libexec/agent/state.d, named like the program.
 *     It prints one JSON value. A line "every N" before it says that the value
 *     changes by itself and is to be read again every N seconds while a page is
 *     open, a line "look PATH" that it does when that file's first line does.
 *
 * Everything is built once at the start and again when something changes:
 * agentctl moves /run/agent/changed around every write, and a config file or
 * a watched answer differs. An answer of before the change is listed under
 * "stale" until its successor is in. What a comparison misses has an end too:
 * the answers are built again after a minute with an open page, and after ten
 * without one. While pages read the file, the values that move all the time
 * (time, gain, brightness) are refreshed every two seconds from the daemons'
 * sockets, without starting a process.
 *
 * Raptor's daemons are asked here by name, in digest_status(), live_values()
 * and streamer_restarted(). Without their sockets these do nothing.
 */
#include <errno.h>
#include <fcntl.h>
#include <dirent.h>
#include <poll.h>
#include <sched.h>
#include <signal.h>
#include <stdbool.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/inotify.h>
#include <sys/prctl.h>
#include <sys/socket.h>
#include <sys/stat.h>
#include <sys/un.h>
#include <sys/wait.h>
#include <time.h>
#include <unistd.h>

#include "agent-state.h"

#define STATE_DIR "/run/agent"
#define STATE_NAME "state.json"
#define STAMP_NAME "changed"
#define COMING_NAME "coming"  /* the web UI's proxy: a write is on its way */
#define AGENTCTL "/usr/sbin/agentctl"
#define PROVIDER_DIR "/usr/libexec/agent/state.d"
#define RSS_DIR "/var/run/rss"

#define MAX_ENTRIES 64
#define MAX_WATCHES 32
#define MAX_MOVING 8
#define MAX_LOOKS 8
#define MAX_OUTPUT (64 * 1024)
#define MAX_REPLY 16384

/* Milliseconds. */
#define LIVE_READ 2000        /* live values, while a page reads the file */
#define LIVE_IDLE 10000       /* live values, otherwise */
#define READ_WINDOW 15000     /* a page counts as open this long after a read */
#define WATCH_READ 10000      /* the watched answers, while a page is open */
#define WATCH_IDLE 30000
#define WATCH_LATE 5000       /* how much later a look may be */
#define SETTLE 3000           /* look again this long after a daemon's change */
#define WATCH_BUILD 1000      /* the watched answers, while agentctl collects them */
#define COMING_LIMIT 5000     /* a write that was announced and does not start */
#define SERIES 5000           /* a write this soon after another is one of several */
#define QUIET 2000            /* no build this long after one of several */
#define COLLECT_READ 60000    /* the oldest an answer of agentctl gets, with a page open */
#define COLLECT_IDLE 600000   /* and without one */
#define ASK_LIMIT 1000        /* one answer of a daemon */
#define WATCH_LIMIT 3000      /* all of them */
#define EXIT_LIMIT 2000       /* a program that has closed its output */
#define RETRY 10000LL         /* a build that brought nothing */
#define RUN_LIMIT 30000       /* a program that hangs */
#define WRITE_LIMIT 35000     /* a write that never reported its end */

struct entry {
    char name[64];
    char *json;
    long long built;          /* monotonic */
    long long retry_at;       /* after a failure */
    int fails;
    int every;                /* seconds, 0: changes only with a write */
    int collected;            /* the collect that printed it last */
    bool provider;
    bool fresh;
};

/* What tells of a change made without agentctl. */
struct watch {
    char daemon[16];          /* empty: a file */
    char text[160];           /* the request, or the path */
    char moving[64];          /* "field=key ...", see watch_line() */
    uint64_t seen;            /* 0: not looked at yet */
    long long answered;
    bool mute;                /* did not answer the last time */
};

/* A field of a watched answer that moves by itself: its value goes into the
 * answers of agentctl in place of theirs. */
struct moving {
    char key[32];             /* "key": as the answers have it */
    char value[24];           /* empty: not known */
};

struct run {
    struct entry *provider;   /* NULL: agentctl */
    bool watched;             /* agentctl watched, else agentctl collect */
    char stamp[64];
    int lines;
};

static struct entry entries[MAX_ENTRIES];
static int n_entries;
static struct watch watches[MAX_WATCHES] = { { .text = "/etc/thingino.json" } };
static int n_watches = 1;
static bool watch_listed;
static long long watched_at = -COLLECT_IDLE;
static struct moving movings[MAX_MOVING];
static int n_movings;
static char looks[MAX_LOOKS][64];  /* of the programs in state.d */
static int n_looks;

static char stamp[64];
static long long stamp_seen;
static long long write_coming;   /* since then, 0: none */
static long long write_ended = -SERIES;
static bool write_series;        /* it came soon after the one before it */
static bool stamp_moved = true;
static struct entry *saved;      /* the provider whose answer a save changed */
static long long last_read = -READ_WINDOW;
static long long first_read;     /* of the pages open now */
static long long next_live;
static bool collect_fresh;
static int collect_fails;
static long long collect_at;
static long long collect_built;
static int collects;
static bool config_moved;        /* a watch differs since the last collect */
static bool collecting;          /* agentctl collect is running */
static bool collect_moved;       /* and a daemon was silent or changed since its start */
static uint64_t collect_daemons;
static ino_t published;
static bool have_daynightd;
static int notify_fd = -1;
static uint64_t status_digest;
static char rss_started[64];
static long long settle_at;
static char live_gain[24];
static char live_brightness[24];
static bool live_exposure;
static volatile sig_atomic_t stop;

static void on_signal(int sig)
{
    (void)sig;
    stop = 1;
}

static long long now_ms(void)
{
    struct timespec t;

    clock_gettime(CLOCK_MONOTONIC, &t);
    return t.tv_sec * 1000LL + t.tv_nsec / 1000000;
}

/* FNV-1a, to tell whether something changed. */
#define DIGEST_START 14695981039346656037ULL

static uint64_t digest_add(uint64_t h, const void *data, size_t len)
{
    const unsigned char *p = data;

    while (len--)
        h = (h ^ *p++) * 1099511628211ULL;
    return h;
}

/* ---- JSON: accept a value or refuse it, so that one bad answer cannot
 * break the file for the others. ---- */

static const char *json_space(const char *p)
{
    while (*p == ' ' || *p == '\t')
        p++;
    return p;
}

static const char *json_text(const char *p)
{
    int i;

    for (p++; *p != '"'; p++) {
        if ((unsigned char)*p < 0x20)
            return NULL;
        if (*p != '\\')
            continue;
        p++;
        if (*p == 'u') {
            for (i = 0; i < 4; i++) {
                p++;
                if (!*p || !strchr("0123456789abcdefABCDEF", *p))
                    return NULL;
            }
        } else if (!*p || !strchr("\"\\/bfnrt", *p)) {
            return NULL;
        }
    }
    return p + 1;
}

static const char *json_number(const char *p)
{
    if (*p == '-')
        p++;
    if (*p == '0')
        p++;
    else if (*p >= '1' && *p <= '9')
        p += strspn(p, "0123456789");
    else
        return NULL;
    if (*p == '.') {
        p++;
        if (!strspn(p, "0123456789"))
            return NULL;
        p += strspn(p, "0123456789");
    }
    if (*p == 'e' || *p == 'E') {
        p++;
        if (*p == '+' || *p == '-')
            p++;
        if (!strspn(p, "0123456789"))
            return NULL;
        p += strspn(p, "0123456789");
    }
    return p;
}

/* The end of the value at p, or NULL. */
static const char *json_value(const char *p, int depth)
{
    char close;

    p = json_space(p);
    if (depth > 32)
        return NULL;
    if (*p == '"')
        return json_text(p);
    if (!strncmp(p, "true", 4) || !strncmp(p, "null", 4))
        return p + 4;
    if (!strncmp(p, "false", 5))
        return p + 5;
    if (*p != '{' && *p != '[')
        return json_number(p);
    close = *p == '{' ? '}' : ']';
    p = json_space(p + 1);
    if (*p == close)
        return p + 1;
    for (;;) {
        if (close == '}') {
            p = json_space(p);
            if (*p != '"' || !(p = json_text(p)))
                return NULL;
            p = json_space(p);
            if (*p++ != ':')
                return NULL;
        }
        if (!(p = json_value(p, depth + 1)))
            return NULL;
        p = json_space(p);
        if (*p == close)
            return p + 1;
        if (*p++ != ',')
            return NULL;
    }
}

static bool json_ok(const char *text)
{
    const char *end = json_value(text, 0);

    return end && !*json_space(end);
}

/* Copy the last "key": string or number or literal of a reply, unquoted. */
static bool json_find(const char *text, const char *key, char *out, size_t size)
{
    char quoted[48];
    size_t len = (size_t)snprintf(quoted, sizeof(quoted), "\"%s\"", key);
    const char *p = text;
    bool found = false;

    out[0] = '\0';
    while ((p = strstr(p, quoted))) {
        const char *v = json_space(p + len);
        size_t n;

        p += len;
        if (*v++ != ':')
            continue;
        v = json_space(v);
        if (*v == '"')
            n = strcspn(++v, "\"");
        else
            n = strcspn(v, ",} \t\r\n");
        if (n >= size)
            continue;
        memcpy(out, v, n);
        out[n] = '\0';
        found = true;
    }
    return found;
}

/* ---- The file ---- */

static struct entry *entry_find(const char *name, size_t len)
{
    int i;

    for (i = 0; i < n_entries; i++)
        if (strlen(entries[i].name) == len && !memcmp(entries[i].name, name, len))
            return &entries[i];
    return NULL;
}

static struct entry *entry_get(const char *name, size_t len)
{
    struct entry *e = entry_find(name, len);
    size_t i;

    if (e)
        return e;
    if (n_entries == MAX_ENTRIES || !len || len >= sizeof(e->name))
        return NULL;
    /* The name becomes a JSON key as it is. */
    for (i = 0; i < len; i++)
        if (!strchr("abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789/_.-", name[i]))
            return NULL;
    e = &entries[n_entries++];
    memset(e, 0, sizeof(*e));
    memcpy(e->name, name, len);
    return e;
}

static void put_text(FILE *out, const char *text)
{
    fputc('"', out);
    for (; *text; text++)
        if (*text != '"' && *text != '\\' && (unsigned char)*text >= 0x20)
            fputc(*text, out);
    fputc('"', out);
}

/* Write an answer, with the numbers of some keys replaced. */
static void put_moving(FILE *out, const char *json, const struct moving *m, int n)
{
    const char *p = json;
    int i;

    while (*p) {
        for (i = 0; *p == '"' && i < n; i++) {
            size_t len = strlen(m[i].key);

            if (!m[i].value[0] || strncmp(p, m[i].key, len) || strchr("{[\"", p[len]))
                continue;
            fprintf(out, "%s%s", m[i].key, m[i].value);
            p += len;
            p += strcspn(p, ",}");
            break;
        }
        if (*p != '"' || i == n)
            fputc(*p++, out);
    }
}

/* What the status bar shows and moves all the time. */
static void put_status(FILE *out, const char *json)
{
    struct moving live[] = {
        { .key = "\"time_now\":" },
        { .key = "\"uptime\":" },
        { .key = "\"total_gain\":" },
        { .key = "\"daynight_brightness\":" },
    };
    struct timespec up;

    snprintf(live[0].value, sizeof(live[0].value), "%lld", (long long)time(NULL));
    clock_gettime(CLOCK_MONOTONIC, &up);
    snprintf(live[1].value, sizeof(live[1].value), "%lld", (long long)up.tv_sec);
    if (live_exposure)
        strcpy(live[2].value, live_gain);
    strcpy(live[3].value, live_brightness);
    put_moving(out, json, live, sizeof(live) / sizeof(live[0]));
}

static bool being_read(void)
{
    /* Without inotify nobody can tell. */
    return notify_fd < 0 || now_ms() - last_read < READ_WINDOW;
}

/* May a page show it? Only what was compared or read again lately, and with no
 * page open that ends: the next page waits for one look, not for a build. */
static bool current(const struct entry *e, long long now)
{
    if (!e->fresh || now - watched_at > WATCH_READ + WATCH_LATE)
        return false;
    if (!e->every)
        return now - e->built <= COLLECT_IDLE + RUN_LIMIT;
    return now - e->built <= e->every * 1000LL + READ_WINDOW;
}

static void publish(void)
{
    static const char path[] = STATE_DIR "/" STATE_NAME;
    static const char temp[] = STATE_DIR "/" STATE_NAME ".tmp";
    const char *sep = "";
    long long now = now_ms();
    struct stat st = { 0 };
    bool bad;
    FILE *out;
    int fd, i;

    fd = open(temp, O_WRONLY | O_CREAT | O_TRUNC | O_NOFOLLOW | O_CLOEXEC, 0600);
    if (fd < 0)
        return;
    out = fdopen(fd, "w");
    if (!out) {
        close(fd);
        return;
    }
    fprintf(out, "{\"version\":1,\"time\":%lld,\"stamp\":", (long long)time(NULL));
    put_text(out, stamp);
    fputs(",\"stale\":[", out);
    for (i = 0; i < n_entries; i++) {
        if (current(&entries[i], now) || !entries[i].json)
            continue;
        fprintf(out, "%s\"%s\"", sep, entries[i].name);
        sep = ",";
    }
    fputs("],\"data\":{", out);
    sep = "";
    for (i = 0; i < n_entries; i++) {
        if (!entries[i].json)
            continue;
        fprintf(out, "%s\"%s\":", sep, entries[i].name);
        if (!strcmp(entries[i].name, "status"))
            put_status(out, entries[i].json);
        else
            put_moving(out, entries[i].json, movings, entries[i].provider ? 0 : n_movings);
        sep = ",";
    }
    fputs("}}\n", out);
    fstat(fd, &st);
    bad = ferror(out) != 0;
    if (fclose(out) != 0 || bad || rename(temp, path) != 0)
        unlink(temp);
    else
        published = st.st_ino;
}

/* ---- Changes ---- */

static void stamp_read(char *into, size_t size)
{
    int fd = open(STATE_DIR "/" STAMP_NAME, O_RDONLY | O_CLOEXEC);
    ssize_t n = fd < 0 ? 0 : read(fd, into, size - 1);

    if (fd >= 0)
        close(fd);
    into[n > 0 ? n : 0] = '\0';
    into[strcspn(into, "\r\n")] = '\0';
}

static void notify_drain(void)
{
    char buf[2048] __attribute__((aligned(__alignof__(struct inotify_event))));
    ssize_t n;

    while (notify_fd >= 0 && (n = read(notify_fd, buf, sizeof(buf))) > 0) {
        const char *p = buf;

        while (p < buf + n) {
            const struct inotify_event *ev = (const void *)p;

            if (ev->len && (ev->mask & IN_OPEN) && !strcmp(ev->name, STATE_NAME)) {
                /* The first read after a pause: look again now, not in 10 s. */
                if (now_ms() - last_read >= READ_WINDOW) {
                    next_live = 0;
                    first_read = now_ms();
                }
                last_read = now_ms();
            }
            if (ev->mask & IN_Q_OVERFLOW ||
                (ev->len && (ev->mask & (IN_MOVED_TO | IN_CLOSE_WRITE)) &&
                    !strcmp(ev->name, STAMP_NAME)))
                stamp_moved = true;
            if (ev->len && (ev->mask & IN_CLOSE_WRITE) && !strcmp(ev->name, COMING_NAME))
                write_coming = now_ms();
            p += sizeof(*ev) + ev->len;
        }
    }
}

static void all_stale(void)
{
    int i;

    collect_fresh = false;
    collect_at = 0;
    for (i = 0; i < n_entries; i++) {
        entries[i].fresh = false;
        entries[i].retry_at = 0;
    }
}

static bool stamp_open(void)
{
    size_t len = strlen(stamp);

    return len > 6 && !strcmp(stamp + len - 6, ".start");
}

/* Has agentctl moved the stamp? Then say in the file that it is outdated.
 * Only after an event for it: to read it is an event too, which would wake
 * the loop again. */
static void stamp_check(void)
{
    char current[sizeof(stamp)];
    const char *name;
    bool was_open = stamp_open();

    notify_drain();
    if (!stamp_moved && notify_fd >= 0)
        return;
    stamp_moved = false;
    stamp_read(current, sizeof(current));
    if (!strcmp(current, stamp))
        return;
    strcpy(stamp, current);
    stamp_seen = now_ms();
    if (!was_open || stamp_open())
        write_series = (write_coming ? write_coming : stamp_seen) - write_ended < SERIES;
    write_coming = 0;
    if (!stamp_open())
        write_ended = stamp_seen;
    name = strstr(stamp, ".now.");
    if (name)
        saved = entry_find(name + 5, strlen(name + 5));
    all_stale();
    publish();
}

static bool write_announced(void)
{
    if (write_coming && now_ms() - write_coming >= COMING_LIMIT)
        write_coming = 0;
    return write_coming != 0;
}

/* When may a build start? Between agentctl's "start" and its "exit" nothing is
 * worth reading, and a page that saves field by field needs the time itself. */
static long long build_from(void)
{
    if (write_announced())
        return write_coming + COMING_LIMIT;
    if (stamp_open())
        return stamp_seen + WRITE_LIMIT;
    return write_series ? stamp_seen + QUIET : 0;
}

/* ---- The daemons' sockets: two bytes of length, then the JSON ---- */

/* 1: answered, 0: no such daemon, -1: no answer in time, which watches_look()
 * is to know of. A write is seen while this waits. */
static int rss_ask(const char *daemon, const char *request, char *reply, size_t size)
{
    struct sockaddr_un addr = { .sun_family = AF_UNIX };
    long long end = now_ms() + ASK_LIMIT;
    size_t len = strlen(request), have = 0, want = 2;
    unsigned char head[2] = { (unsigned char)(len >> 8), (unsigned char)len };
    int fd = socket(AF_UNIX, SOCK_STREAM | SOCK_CLOEXEC | SOCK_NONBLOCK, 0);
    int result = -1, i;

    if (fd < 0)
        return -1;
    snprintf(addr.sun_path, sizeof(addr.sun_path), RSS_DIR "/%s.sock", daemon);
    if (connect(fd, (struct sockaddr *)&addr, sizeof(addr)) != 0) {
        if (errno == ENOENT || errno == ECONNREFUSED)
            result = 0;
        goto out;
    }
    if (send(fd, head, 2, MSG_NOSIGNAL) != 2 ||
        send(fd, request, len, MSG_NOSIGNAL) != (ssize_t)len)
        goto out;
    while (have < want) {
        struct pollfd p[2] = {
            { .fd = fd, .events = POLLIN },
            { .fd = notify_fd, .events = POLLIN },
        };
        long long now = now_ms();
        ssize_t n;

        if (stop || now >= end || (poll(p, 2, (int)(end - now)) < 0 && errno != EINTR))
            goto out;
        if (p[1].revents)
            stamp_check();
        if (!p[0].revents)
            continue;
        n = have < 2 ? recv(fd, head + have, 2 - have, 0) :
            recv(fd, reply + have - 2, want - have, 0);
        if (n < 0 && (errno == EAGAIN || errno == EINTR))
            continue;
        if (n <= 0)
            goto out;
        have += (size_t)n;
        if (have == 2 && want == 2) {
            want += (size_t)(head[0] << 8 | head[1]);
            if (want - 2 >= size)
                goto out;
        }
    }
    reply[have - 2] = '\0';
    if (have > 2)
        result = 1;
out:
    close(fd);
    /* agentctl may be building without its answer too. */
    collect_moved |= result < 0;
    for (i = 0; result < 0 && i < n_watches; i++)
        watches[i].mute |= !strcmp(watches[i].daemon, daemon);
    return result;
}

/* agent_exposure_brightness() of agent-lib, in the same integers. */
static int exposure_brightness(long long exposure, long long gain)
{
    long long e = exposure * gain / 256, x, m;
    int n = 0, f = 0, i, value;

    if (e < 1)
        e = 1;
    for (x = e; x >= 2; x /= 2)
        n++;
    m = n > 16 ? e >> (n - 16) : e << (16 - n);
    for (i = 0; i < 8; i++) {
        m = m * m / 65536;
        f *= 2;
        if (m >= 131072) {
            m /= 2;
            f++;
        }
    }
    value = ((6291 - (n * 256 + f)) * 100 + 2295) / 4590;
    return value < 0 ? 0 : value > 100 ? 100 : value;
}

static bool installed(const char *name)
{
    static const char *const dirs[] = { "/usr/sbin", "/usr/bin", "/sbin", "/bin" };
    char path[64];
    size_t i;

    for (i = 0; i < sizeof(dirs) / sizeof(dirs[0]); i++) {
        snprintf(path, sizeof(path), "%s/%s", dirs[i], name);
        if (access(path, X_OK) == 0)
            return true;
    }
    return false;
}

static void first_line(const char *path, char *out, size_t size)
{
    FILE *in = fopen(path, "re");

    out[0] = '\0';
    if (!in)
        return;
    if (!fgets(out, (int)size, in))
        out[0] = '\0';
    out[strcspn(out, "\r\n")] = '\0';
    fclose(in);
}

static uint64_t digest_file(uint64_t h, const char *path)
{
    struct stat st;

    if (stat(path, &st) != 0)
        return digest_add(h, "-", 1);
    h = digest_add(h, &st.st_mtim.tv_sec, sizeof(st.st_mtim.tv_sec));
    h = digest_add(h, &st.st_mtim.tv_nsec, sizeof(st.st_mtim.tv_nsec));
    h = digest_add(h, &st.st_ino, sizeof(st.st_ino));
    return digest_add(h, &st.st_size, sizeof(st.st_size));
}

/* What the status shows and changes without agentctl. */
static uint64_t digest_status(void)
{
    static const char *const paths[] = {
        "/tmp/network-restart.txt", "/tmp/streamer-restart.txt",
        "/tmp/colormode.txt", "/tmp/ircutmode.txt", STATE_DIR "/raptor-privacy",
        "/run/thingino/daynight_mode",
    };
    static char reply[MAX_REPLY];
    char text[32];
    uint64_t h = DIGEST_START;
    size_t i;

    for (i = 0; i < sizeof(paths) / sizeof(paths[0]); i++)
        h = digest_file(h, paths[i]);
    first_line("/sys/class/net/wg0/operstate", text, sizeof(text));
    h = digest_add(h, text, strlen(text) + 1);
    for (i = 0; i < (size_t)n_looks; i++) {
        first_line(looks[i], text, sizeof(text));
        h = digest_add(h, text, strlen(text) + 1);
    }
    if (access(RSS_DIR, F_OK) != 0)
        return h;
    if (rss_ask("ric", "{\"cmd\":\"status\"}", reply, sizeof(reply)) > 0) {
        json_find(reply, "state", text, sizeof(text));
        h = digest_add(h, text, strlen(text) + 1);
        json_find(reply, "mode", text, sizeof(text));
        h = digest_add(h, text, strlen(text) + 1);
    }
    if (rss_ask("rmr", "{\"cmd\":\"status\"}", reply, sizeof(reply)) > 0) {
        static const char *const keys[] = { "mode", "enabled", "recording" };

        for (i = 0; i < sizeof(keys) / sizeof(keys[0]); i++) {
            json_find(reply, keys[i], text, sizeof(text));
            h = digest_add(h, text, strlen(text) + 1);
        }
    }
    return h;
}

static void live_values(void)
{
    static char reply[MAX_REPLY];
    char exposure[24], *end;
    long long us, gain;

    live_exposure = false;
    live_brightness[0] = '\0';
    if (have_daynightd) {
        first_line("/run/thingino/daynight_brightness", live_brightness, sizeof(live_brightness));
        if (!json_ok(live_brightness))
            live_brightness[0] = '\0';
    }
    if (access(RSS_DIR "/rvd.sock", F_OK) != 0 ||
        rss_ask("rvd", "{\"cmd\":\"get-exposure\"}", reply, sizeof(reply)) <= 0)
        return;
    if (!json_find(reply, "total_gain", live_gain, sizeof(live_gain)) || !json_ok(live_gain))
        return;
    live_exposure = true;
    if (have_daynightd || !json_find(reply, "exposure_us", exposure, sizeof(exposure)))
        return;
    us = strtoll(exposure, &end, 10);
    if (*end || end == exposure || us < 0 || us > 100000000)
        return;
    gain = strtoll(live_gain, &end, 10);
    if (*end || end == live_gain || gain < 0 || gain > 1000000000)
        return;
    snprintf(live_brightness, sizeof(live_brightness), "%d", exposure_brightness(us, gain));
}

/* A restarted streamer: rvd's pid file is another one. */
static bool streamer_restarted(void)
{
    char current[sizeof(rss_started)];
    struct stat st;
    bool changed;

    if (stat(RSS_DIR "/rvd.pid", &st) != 0)
        strcpy(current, "down");
    else
        snprintf(current, sizeof(current), "%lld.%lu", (long long)st.st_mtime,
            (unsigned long)st.st_ino);
    changed = rss_started[0] && strcmp(rss_started, current) != 0;
    strcpy(rss_started, current);
    return changed;
}

/* Keep the moving fields of a watched answer, and take them out of it. */
static void moving_take(const struct watch *w, char *reply)
{
    char pairs[sizeof(w->moving)], quoted[40], *pair, *rest = pairs;
    int i;

    strcpy(pairs, w->moving);
    while ((pair = strtok_r(rest, " ", &rest))) {
        char *key = strchr(pair, '='), *at;
        struct moving *m = NULL;
        size_t len;

        if (!key)
            continue;
        *key++ = '\0';
        snprintf(quoted, sizeof(quoted), "\"%.28s\":", key);
        for (i = 0; i < n_movings && !m; i++)
            if (!strcmp(movings[i].key, quoted))
                m = &movings[i];
        if (!m && n_movings < MAX_MOVING) {
            m = &movings[n_movings++];
            strcpy(m->key, quoted);
        }
        if (!m)
            continue;
        m->value[0] = '\0';
        snprintf(quoted, sizeof(quoted), "\"%.28s\":", pair);
        at = strstr(reply, quoted);
        if (!at)
            continue;
        at += strlen(quoted);
        len = strcspn(at, ",}");
        if (len >= sizeof(m->value))
            continue;
        memcpy(m->value, at, len);
        m->value[len] = '\0';
        if (!json_ok(m->value))
            m->value[0] = '\0';
        memmove(at, at + len, strlen(at + len) + 1);
    }
}

/* Which daemons run: each has a socket of its own from its start. */
static uint64_t digest_daemons(void)
{
    uint64_t h = DIGEST_START;
    char path[64];
    int i;

    for (i = 0; i < n_watches; i++) {
        if (!watches[i].daemon[0])
            continue;
        snprintf(path, sizeof(path), RSS_DIR "/%.15s.sock", watches[i].daemon);
        h = digest_file(h, path);
    }
    return h;
}

/* Compare what is watched, and have everything built again if any of it
 * differs from the last look. Each is compared by itself: a daemon that does
 * not answer in time says nothing, and hides nothing of the others. What was
 * built without its answer is built again once it answers. Also done while
 * agentctl collects, more often than raptorctl gives up on a daemon. */
static void watches_look(void)
{
    static char reply[MAX_REPLY];
    long long end = now_ms() + WATCH_LIMIT, at = collect_at;
    const char *mute = "";
    bool moved = false, gone = false;
    int i;

    for (i = 0; i < n_watches; i++) {
        struct watch *w = &watches[i];
        uint64_t h = DIGEST_START;

        if (!w->daemon[0]) {
            h = digest_file(h, w->text);
        } else {
            int got = -1;

            if (strcmp(w->daemon, mute) != 0 && now_ms() < end)
                got = rss_ask(w->daemon, w->text, reply, sizeof(reply));
            if (got <= 0)
                reply[0] = '\0';
            /* Without an answer the collected values are the later ones. */
            moving_take(w, reply);
            if (got < 0) {
                mute = w->daemon;
                w->mute = true;
                continue;
            }
            moved |= w->mute && (collecting || collect_built > w->answered);
            w->mute = false;
            w->answered = now_ms();
            h = digest_add(h, reply, strlen(reply));
            gone |= !got && w->seen && h != w->seen;
        }
        moved |= w->seen && h != w->seen;
        w->seen = h;
    }
    watched_at = now_ms();
    if (!moved)
        return;
    config_moved = true;
    collect_moved = true;
    all_stale();
    /* Not before a restarted streamer has settled, nor at once without a
     * daemon that has just gone: it may be back in a moment. */
    if (gone || at > watched_at + SETTLE)
        at = watched_at + SETTLE;
    if (at > watched_at)
        collect_at = at;
}

/* ---- Building ---- */

static void entry_set(struct entry *e, const char *json)
{
    char *copy = strdup(json);

    if (!copy)
        return;
    free(e->json);
    e->json = copy;
    e->built = now_ms();
    e->fresh = true;
}

/* A line of `agentctl collect`: an answer, by its API path. */
static void collect_line(char *line)
{
    char *json = strchr(line, ' ');
    struct entry *e;

    if (line[0] != '/' || !json)
        return;
    *json++ = '\0';
    e = json_ok(json) ? entry_get(line, strlen(line)) : NULL;
    if (!e)
        return;
    entry_set(e, json);
    if (collect_moved || digest_daemons() != collect_daemons)
        e->fresh = false;
    e->collected = collects;
}

/*
 * A line of `agentctl watched`:
 *   file PATH              a config file: build again when it changes
 *   DAEMON REQUEST         an answer of a daemon: build again when it differs
 *   DAEMON REQUEST F=K ... the same, but its field F moves by itself: it is not
 *                          compared, and is the value of K in the answers
 */
static void watch_line(char *line)
{
    char *text = strchr(line, ' '), *moving;
    const char *daemon = line;
    int i;

    if (!text)
        return;
    *text++ = '\0';
    if (!strcmp(line, "file"))
        daemon = "";
    moving = *daemon ? strstr(text, "} ") : NULL;
    if (moving) {
        moving[1] = '\0';
        moving += 2;
    }
    for (i = 0; i < n_watches; i++)
        if (!strcmp(watches[i].daemon, daemon) && !strcmp(watches[i].text, text))
            return;
    if (n_watches == MAX_WATCHES || strchr(daemon, '/') ||
        (moving && strlen(moving) >= sizeof(watches[0].moving)) ||
        strlen(daemon) >= sizeof(watches[0].daemon) || strlen(text) >= sizeof(watches[0].text))
        return;
    strcpy(watches[n_watches].daemon, daemon);
    strcpy(watches[n_watches].moving, moving ? moving : "");
    strcpy(watches[n_watches++].text, text);
}

static void look_line(const char *path)
{
    int i;

    for (i = 0; i < n_looks; i++)
        if (!strcmp(looks[i], path))
            return;
    if (n_looks < MAX_LOOKS && strlen(path) < sizeof(looks[0]))
        strcpy(looks[n_looks++], path);
}

static void provider_line(struct entry *e, char *line)
{
    if (!strncmp(line, "look ", 5))
        look_line(line + 5);
    else if (!strncmp(line, "every ", 6))
        e->every = atoi(line + 6);
    else if (strncmp(line, "{\"error\"", 8) && json_ok(line)) /* a script's refusal is no value */
        entry_set(e, line);
}

/* A write makes a build worthless, and is slowed down by it. */
static bool overtaken(const struct run *run)
{
    return strcmp(run->stamp, stamp) != 0 || write_announced();
}

/* Take a line, unless something was written since the program started. */
static bool run_line(struct run *run, char *line)
{
    stamp_check();
    if (strcmp(run->stamp, stamp))
        return false;
    run->lines++;
    if (run->provider)
        provider_line(run->provider, line);
    else if (run->watched)
        watch_line(line);
    else
        collect_line(line);
    return true;
}

static void live_tick(void)
{
    long long now, aged = watched_at + WATCH_READ + WATCH_LATE + 1;

    live_values();
    publish();
    now = now_ms();
    next_live = now + (being_read() ? LIVE_READ : LIVE_IDLE);
    /* The file has to say so when its answers are no longer current. */
    if (aged > now && aged < next_live)
        next_live = aged;
}

/* The end of a program that has closed its output. Was it a good one? */
static bool program_ended(pid_t pid)
{
    long long end = now_ms() + EXIT_LIMIT;
    struct pollfd p = { .fd = notify_fd, .events = POLLIN };
    int status = 0;
    pid_t got;

    while ((got = waitpid(pid, &status, WNOHANG)) == 0 && !stop && now_ms() < end)
        if (poll(&p, 1, 20) > 0)
            stamp_check();
    if (got == pid)
        return WIFEXITED(status) && WEXITSTATUS(status) == 0;
    kill(-pid, SIGKILL);
    while (waitpid(pid, &status, 0) < 0 && errno == EINTR)
        ;
    return false;
}

/* Run a program and take its lines as they come. False if it failed, hung,
 * or was overtaken by a write. */
static bool run_program(const char *path, const char *arg, struct run *run)
{
    static char buf[MAX_OUTPUT];
    long long end = now_ms() + RUN_LIMIT;
    size_t have = 0;
    bool ok = true;
    int fds[2];
    pid_t pid;

    strcpy(run->stamp, stamp);
    run->lines = 0;
    if (pipe(fds) != 0)
        return false;
    pid = fork();
    if (pid < 0) {
        close(fds[0]);
        close(fds[1]);
        return false;
    }
    if (pid == 0) {
        int null = open("/dev/null", O_RDWR);

        setpgid(0, 0);
        dup2(null, STDIN_FILENO);
        dup2(fds[1], STDOUT_FILENO);
        dup2(null, STDERR_FILENO);
        if (null > 2)
            close(null);
        close(fds[0]);
        close(fds[1]);
        signal(SIGTERM, SIG_DFL);
        signal(SIGINT, SIG_DFL);
        execl(path, path, arg, (char *)NULL);
        _exit(127);
    }
    setpgid(pid, pid);
    close(fds[1]);
    fcntl(fds[0], F_SETFD, FD_CLOEXEC);
    while (ok) {
        struct pollfd p[2] = {
            { .fd = fds[0], .events = POLLIN },
            { .fd = notify_fd, .events = POLLIN },
        };
        long long now = now_ms(), next;
        char *line, *nl;
        ssize_t n;

        if (stop || now >= end || overtaken(run)) {
            ok = false;
            break;
        }
        /* A long build must not make the file look abandoned. */
        if (now >= next_live) {
            live_tick();
            now = now_ms();
        }
        next = next_live;
        /* Once is enough: the build does not count then. */
        if (collecting && !collect_moved) {
            if (now - watched_at >= WATCH_BUILD) {
                watches_look();
                now = now_ms();
            }
            if (next > watched_at + WATCH_BUILD)
                next = watched_at + WATCH_BUILD;
        }
        if (poll(p, 2, (int)(next > now ? next - now : 0)) < 0 && errno != EINTR) {
            ok = false;
            break;
        }
        if (p[1].revents) {
            stamp_check();
        }
        if (!(p[0].revents & (POLLIN | POLLHUP | POLLERR)))
            continue;
        n = read(fds[0], buf + have, sizeof(buf) - 1 - have);
        if (n < 0 && errno == EINTR)
            continue;
        if (n <= 0) {
            /* A last line without its newline. */
            buf[have] = '\0';
            if (have && (ok = run_line(run, buf)))
                publish();
            break;
        }
        have += (size_t)n;
        buf[have] = '\0';
        line = buf;
        while (ok && (nl = memchr(line, '\n', have - (size_t)(line - buf)))) {
            *nl = '\0';
            ok = run_line(run, line);
            line = nl + 1;
        }
        have -= (size_t)(line - buf);
        memmove(buf, line, have);
        if (have == sizeof(buf) - 1)
            ok = false;
        else if (ok && run->lines)
            publish();
    }
    close(fds[0]);
    if (!ok)
        kill(-pid, SIGKILL);
    return program_ended(pid) && ok;
}

static void providers_find(void)
{
    DIR *dir = opendir(PROVIDER_DIR);
    struct dirent *d;

    while (dir && (d = readdir(dir))) {
        struct entry *e;

        if (d->d_name[0] == '.' || !(e = entry_get(d->d_name, strlen(d->d_name))))
            continue;
        e->provider = true;
    }
    if (dir)
        closedir(dir);
}

/* Build a provider's value; after a failure wait longer each time. */
static void provider_run(struct entry *e)
{
    struct run run = { .provider = e };
    char path[sizeof(PROVIDER_DIR) + sizeof(e->name) + 1];
    long long before = e->built;

    snprintf(path, sizeof(path), PROVIDER_DIR "/%s", e->name);
    run_program(path, NULL, &run);
    if (e->built != before) {
        e->fails = 0;
        e->retry_at = 0;
    } else if (!overtaken(&run)) {
        if (e->fails < 5)
            e->fails++;
        e->retry_at = now_ms() + (RETRY << (e->fails - 1));
    }
}

/* Has an answer that only a change makes stale got too old? With a page just
 * opened, its other requests go first. */
static bool too_old(long long built, long long now)
{
    return now - built >= COLLECT_IDLE ||
        (now - built >= COLLECT_READ && being_read() && now - first_read >= SETTLE);
}

/* Is it time to build this one? If not yet, *next gets when. */
static bool provider_due(const struct entry *e, long long now, long long *next)
{
    long long at = 0;

    if (!e->provider)
        return false;
    if (e->every && e->json && !being_read())
        return false;
    if (e->fresh && e->every) {
        at = e->built + e->every * 1000LL;
    } else if (e->fresh && !too_old(e->built, now)) {
        return false;
    }
    if (at < e->retry_at)
        at = e->retry_at;
    if (at <= now)
        return true;
    if (at < *next)
        *next = at;
    return false;
}

/* What is watched is looked at before the build: a change during it still shows. */
static void collect_run(void)
{
    struct run run = { 0 }, list = { .watched = true };
    bool ok;
    int i;

    if (!watch_listed) {
        watch_listed = run_program(AGENTCTL, "watched", &list);
        watches_look();
    }
    collects++;
    collect_moved = false;
    collect_daemons = digest_daemons();
    collecting = true;
    ok = run_program(AGENTCTL, "collect", &run);
    if (ok && !collect_moved)
        watches_look();
    collecting = false;
    if (ok && digest_daemons() != collect_daemons)
        collect_moved = true;
    if (collect_moved)
        all_stale();
    if (ok && !collect_moved) {
        collect_fresh = true;
        collect_fails = 0;
        collect_built = now_ms();
        config_moved = false;
        /* An answer that is not given any more: the scripts say why. */
        for (i = 0; i < n_entries; i++) {
            if (entries[i].provider || entries[i].collected == collects)
                continue;
            free(entries[i].json);
            entries[i].json = NULL;
        }
        publish();
    } else if (!overtaken(&run)) {
        if (collect_fails < 5)
            collect_fails++;
        collect_at = now_ms() + ((collect_moved ? SETTLE : RETRY) << (collect_fails - 1));
    }
}

/* Build one thing that is due, then return at once; else say when the next is. */
static long long build_step(void)
{
    struct entry *status = entry_find("status", 6);
    long long now = now_ms(), next = now + LIVE_IDLE;
    bool status_due, collect_due;
    int i;

    if ((write_announced() || stamp_open()) && build_from() > now)
        return build_from();
    if (saved) {
        struct entry *e = saved;

        saved = NULL;
        if (e->provider && provider_due(e, now, &next)) {
            provider_run(e);
            return now;
        }
    }
    if (build_from() > now)
        return build_from();
    collect_due = (!collect_fresh || too_old(collect_built, now)) && collect_at <= now;
    if (collect_due) {
        watches_look();
        collect_due = collect_at <= now_ms();
    }
    status_due = status && provider_due(status, now, &next);
    if (collect_due) {
        /* A page waits for the configuration when that is what changed; else
         * for the status bar, which every page shows and which takes least. */
        if (!status_due || status->fresh || (collect_built && config_moved)) {
            collect_run();
            return now;
        }
    }
    if (status_due) {
        provider_run(status);
        return now;
    }
    if (!collect_fresh && collect_at < next)
        next = collect_at;
    for (i = 0; i < n_entries; i++) {
        if (provider_due(&entries[i], now, &next)) {
            provider_run(&entries[i]);
            return now;
        }
    }
    return next;
}

/* ---- The loop ---- */

/* The values that change by themselves are to be read again. */
static void moving_stale(void)
{
    int i;

    for (i = 0; i < n_entries; i++)
        if (entries[i].every)
            entries[i].fresh = false;
}

/* Look for what changed without agentctl, and bring the live values up to date. */
static void look(void)
{
    long long now = now_ms();
    uint64_t h = digest_status();

    if (h != status_digest) {
        /* A filter or a lamp follows a moment after the daemon's word. */
        if (status_digest)
            settle_at = now + SETTLE;
        status_digest = h;
        moving_stale();
    } else if (settle_at && now >= settle_at) {
        settle_at = 0;
        moving_stale();
    }
    if (streamer_restarted() || (collect_fresh && digest_daemons() != collect_daemons)) {
        all_stale();
        collect_at = now + SETTLE;
    } else if (watched_at < first_read ||
        now - watched_at >= (being_read() ? WATCH_READ : WATCH_IDLE)) {
        watches_look();
    }
    live_tick();
}

static void keep(void)
{
    struct stat st;

    mkdir(STATE_DIR, 0755);
    notify_fd = inotify_init1(IN_NONBLOCK | IN_CLOEXEC);
    if (notify_fd >= 0 &&
        inotify_add_watch(notify_fd, STATE_DIR, IN_OPEN | IN_CLOSE_WRITE | IN_MOVED_TO) < 0) {
        close(notify_fd);
        notify_fd = -1;
    }
    have_daynightd = installed("daynightd");
    providers_find();
    stamp_read(stamp, sizeof(stamp));
    stamp_seen = now_ms();
    streamer_restarted();

    while (!stop) {
        struct pollfd p = { .fd = notify_fd, .events = POLLIN };
        long long next, now;

        stamp_check();
        now = now_ms();
        if (now >= next_live)
            look();
        next = build_step();
        if (next_live < next)
            next = next_live;
        now = now_ms();
        if (next > now)
            poll(&p, 1, (int)(next - now));
    }
    /* Not the file of a successor. */
    if (stat(STATE_DIR "/" STATE_NAME, &st) == 0 && st.st_ino == published)
        unlink(STATE_DIR "/" STATE_NAME);
}

pid_t agent_state_start(int listen_fd, int client_fd)
{
    struct sched_param normal = { 0 };
    pid_t parent = getpid();
    pid_t pid = fork();

    if (pid != 0)
        return pid;
    close(listen_fd);
    close(client_fd);
    signal(SIGTERM, on_signal);
    signal(SIGINT, on_signal);
    signal(SIGCHLD, SIG_DFL);
    prctl(PR_SET_PDEATHSIG, SIGTERM);
    /* With TLS the listener is a real-time process, for its answers alone. */
    sched_setscheduler(0, SCHED_OTHER, &normal);
    if (getppid() == parent)
        keep();
    _exit(0);
}
