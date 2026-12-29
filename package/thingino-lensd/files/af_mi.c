/*
 * af_mi.c -- lensd's autofocus feed on SigmaStar (af.h): the two focus values
 * an autofocus head (the JL12D2's CAM-YS183) needs every frame, from the
 * ISP's AF statistics through the MI libraries.
 *
 * The lens board runs the focus search itself; it needs, once per frame, the
 * two focus values the SoC's AF statistics give. Everything here was measured
 * on a running stock unit (V3.3.2.4), not inferred:
 *
 *   port     57600 8N1 raw, VMIN = VTIME = 0
 *   startup  "END"+0xD7 x8 at 60 ms, then "VER"+0xED (reply: version text)
 *   frame    51 01 04 78 01 0d FVa_H FVa_L FVb_H FVb_L 01 DN 03 NP 00 CK
 *            CK = sum(bytes 0..14) & 0xff; DN = day/night (00 day / 01 night),
 *            NP = night param (00 day / 32 night). The integrated IR-cut/AF/zoom
 *            head drives the physical IR-cut filter from DN -- this is what the
 *            stock comm_server sends; gpio /dev/irled is vestigial on the PTZ.
 *            Set DN with the "day" / "night" FIFO command.
 *   FVx      (field0 + field1 + field3 + field4 of AF window x) >> 9,
 *            window 0 for FVa, window 1 for FVb (40-bit counters, 5 fields x
 *            16 windows); fit to the wire with a relative error of 1e-4
 *   AF setup stock's window/filter/filter-sq structs (stock_af.h); without
 *            them the vendor default 4x4 grid gives values ~100x smaller
 *
 * Commands, on lensd's FIFO: day | night (DN), trace [secs] (log every
 * frame's focus values to syslog).
 *
 * -d/-n: the two GPIOs ric pulses on a day/night change (raptor.conf [ircut]
 * gpio_ircut and gpio_ircut2; S33lensd passes them). On the JL12D2 they reach
 * no IR-cut coil (its D5 header is unpopulated), but they are a clean day/night
 * signal: lensd reads them and mirrors the mode into DN, which is what moves the
 * head's filter. Without them DN changes only with the "day" / "night" commands.
 * The pins only pulse on a change, so -m gives the mode to start in (S33lensd
 * asks ric): without it a lensd started after dark keeps the filter in, and
 * the night picture goes dark, until the next change.
 */
#include <dlfcn.h>
#include <fcntl.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <syslog.h>
#include <termios.h>
#include <time.h>
#include <unistd.h>

#include "af.h"
#include "lensd.h"
#include "stock_af.h"

typedef int (*mi_get_fn)(unsigned int dev, unsigned int chn, void *data);

static struct {
	mi_get_fn get_stats, get_window;
	mi_get_fn set_window, set_filter, set_filter_sq;
} isp;

static ms_t trace_until;	/* "trace <secs>": log every frame's FVs until then */
static int night_mode;		/* 0 day (filter in) / 1 night (filter out); byte 11 to the head */

/*
 * The verbose heartbeat: the two focus values every 5 s. In syslog it filled
 * the 64 KB ring in under two hours by itself and pushed every other
 * daemon's lines out, so it has a file of its own, in RAM, started over once
 * it reaches FV_LOG_MAX. "trace <secs>" still logs every frame to syslog.
 */
#define FV_LOG "/tmp/lensd.log"
#define FV_LOG_MAX (64 * 1024)

static void fv_log(unsigned int fva, unsigned int fvb)
{
	static FILE *f;
	char ts[24];
	time_t now = time(NULL);
	struct tm tm;

	if (f && ftell(f) >= FV_LOG_MAX) {
		fclose(f);
		f = NULL;
	}
	if (!f)
		f = fopen(FV_LOG, "w");
	localtime_r(&now, &tm);
	strftime(ts, sizeof(ts), "%b %e %H:%M:%S", &tm);
	if (f) {
		fprintf(f, "%s FVa %u FVb %u\n", ts, fva, fvb);
		fflush(f);
	}
	fprintf(stderr, "FVa %u FVb %u\n", fva, fvb);
}

static uint64_t u40(const uint8_t *p)
{
	return (uint64_t)p[0] | (uint64_t)p[1] << 8 | (uint64_t)p[2] << 16 |
	       (uint64_t)p[3] << 24 | (uint64_t)p[4] << 32;
}

/* ric pulses its day pin (-d) or its night pin (-n) on each day/night change.
 * Read them: day pin high = day, night pin high = night, both low (rest) =
 * hold the last mode. The mode goes out as AF-frame byte 11, which is what
 * moves the physical IR-cut filter in the head. -1: no pin, nothing read. */
static int day_gpio = -1, night_gpio = -1;

static int gpio_val(int pin)
{
	char path[64], c = 0;
	int fd, r;

	if (pin < 0)
		return -1;
	snprintf(path, sizeof(path), "/sys/class/gpio/gpio%d/value", pin);
	fd = open(path, O_RDONLY);
	if (fd < 0)
		return -1;
	r = read(fd, &c, 1);
	close(fd);
	return r == 1 ? (c == '1') : -1;
}

/* ric's pulse is 250 ms, so whatever waits here has to read the pins often */
static void read_pins(void)
{
	if (gpio_val(day_gpio) == 1)
		night_mode = 0;
	else if (gpio_val(night_gpio) == 1)
		night_mode = 1;
}

static void handshake(int fd)
{
	unsigned char end[4] = {'E', 'N', 'D', 0}, ver[4] = {'V', 'E', 'R', 0};
	char txt[64] = "";
	ms_t t0;
	int i;

	sum_tail(end, 4);
	sum_tail(ver, 4);
	for (i = 0; i < 8; i++) {
		put(fd, end, 4);
		read_pins();
		usleep(60000);
	}
	tcflush(fd, TCIFLUSH);
	put(fd, ver, 4);
	for (t0 = now_ms(); now_ms() - t0 < 1000;) {
		ssize_t n = read(fd, txt + strlen(txt), sizeof(txt) - 1 - strlen(txt));

		if (n > 0)
			txt[strlen(txt) + n] = 0;
		read_pins();
		usleep(20000);
	}
	for (i = 0; txt[i]; i++)
		if (txt[i] < 32 || txt[i] > 126)
			txt[i] = '.';
	logm(LOG_INFO, "lens board version: %s", txt[0] ? txt : "(no reply)");
}

/* ---- ISP --------------------------------------------------------------- */

/*
 * The vendor libraries are linked in (NEEDED), not dlopen'd: libmi_isp and
 * libcus3a call each other (MI_ISP_GENERAL_* <-> Cus3A_*), and uClibc
 * resolves a dlopen'd library's lazy calls only against what was loaded
 * before it, so whichever of the two comes second is unreachable from the
 * first and the AF setters die at their first call. Loaded at startup they
 * share the program's global scope. The symbols are still looked up by name
 * so a missing one is a logged error rather than a load failure.
 */
static int isp_load(void)
{
	void *hsys, *hisp;

	hsys = hisp = dlopen(NULL, RTLD_LAZY);
	if (!hsys) {
		logm(LOG_ERR, "dlopen: %s", dlerror());
		return -1;
	}
	isp.get_stats = (mi_get_fn)dlsym(hisp, "MI_ISP_CUS3A_GetAFStats");
	isp.get_window = (mi_get_fn)dlsym(hisp, "MI_ISP_CUS3A_GetAFWindow");
	isp.set_window = (mi_get_fn)dlsym(hisp, "MI_ISP_CUS3A_SetAFWindow");
	isp.set_filter = (mi_get_fn)dlsym(hisp, "MI_ISP_CUS3A_SetAFFilter");
	isp.set_filter_sq = (mi_get_fn)dlsym(hisp, "MI_ISP_CUS3A_SetAFFilterSq");
	if (!isp.get_stats || !isp.get_window || !isp.set_window || !isp.set_filter ||
	    !isp.set_filter_sq) {
		logm(LOG_ERR, "missing MI_ISP_CUS3A AF symbols");
		return -1;
	}
	return ((int (*)(unsigned short))dlsym(hsys, "MI_SYS_Init"))(0);
}

/*
 * A call for an ISP channel that does not exist oopses the vendor's MI module
 * and leaves its device locked, so the next rvd hangs. raptor stops lensd
 * before it takes rvd down (the raptor.d hook); this is for an rvd that ends
 * any other way. Every ISP call is made only while the process that has
 * channel 0 runs, for one that is killed, and while rvd's main ring exists,
 * for one that exits: it unlinks its rings before it destroys the channel,
 * and a killed one leaves them. An rvd that ends during a call can still be
 * met.
 */
#define RVD_RING "/dev/shm/rss_ring_main"
#define ISP_PROC "/proc/mi_modules/mi_isp/mi_isp0"
#define PF_EXITING 0x4	/* linux/sched.h: set before the kernel closes its files */

/* the process that has ISP channel 0 started, 0 for none, -1 when the MI
 * module does not say */
static int isp_channel_pid(void)
{
	char line[256];
	int c, dev, chn, pass, on, pid = 0, table = 0, started = 0, seen = 0;
	FILE *f = fopen(ISP_PROC, "r");

	if (!f)
		return -1;
	while (fgets(line, sizeof(line), f)) {
		if (strstr(line, "ChnId")) {
			table = strstr(line, "user_pid") ? 1 : strstr(line, "PassId") && strstr(line, " start ") ? 2 : 0;
			seen |= table;
			continue;
		}
		if (table == 1 && sscanf(line, "%d %*x %*x %d", &chn, &c) == 2) {
			if (chn == 0)
				pid = c;
		} else if (table == 1) {
			table = 0;
		} else if (table == 2 && sscanf(line, "%d %d %d %d", &dev, &chn, &pass, &on) == 4) {
			if (dev == 0 && chn == 0 && pass == 0)
				started = on;
		}
	}
	fclose(f);
	if (seen != 3)
		return -1;
	return started ? pid : 0;
}

/* pid's start time, 0 when it is gone or going */
static unsigned long long running_since(int pid)
{
	char path[32], line[512], *p;
	unsigned long flags = 0;
	unsigned long long t = 0;
	char st = 0;
	FILE *f;

	snprintf(path, sizeof(path), "/proc/%d/stat", pid);
	f = fopen(path, "r");
	if (!f)
		return 0;
	p = fgets(line, sizeof(line), f) ? strrchr(line, ')') : NULL;
	fclose(f);
	/* state, 5 fields, flags, 12 fields, starttime */
	if (!p || sscanf(p + 1, " %c %*d %*d %*d %*d %*d %lu %*u %*u %*u %*u %*u %*u %*d %*d %*d %*d %*d %*d %llu",
			 &st, &flags, &t) != 3)
		return 0;
	return st == 'Z' || st == 'X' || (flags & PF_EXITING) ? 0 : t;
}

static int isp_up(void)
{
	static int isp_pid, misses, said;
	static unsigned long long since;
	static ms_t looked;

	if (access(RVD_RING, F_OK))
		return 0;
	if (isp_pid > 0 && running_since(isp_pid) == since)
		return 1;
	if (isp_pid > 0) {
		logm(LOG_WARNING, "the ISP channel's process %d is gone: no focus values until there is another", isp_pid);
		misses = 0;
		looked = 0;
	}
	isp_pid = 0;
	/* the read takes about 0.1 s: once a second, then every 5 s */
	if (looked && now_ms() - looked < (misses < 30 ? 1000 : 5000))
		return 0;
	looked = now_ms();
	misses++;
	isp_pid = isp_channel_pid();
	if (isp_pid < 0 && !said) {
		said = 1;
		logm(LOG_ERR, "%s does not say who has the ISP channel: no focus values", ISP_PROC);
	}
	since = isp_pid > 0 ? running_since(isp_pid) : 0;
	if (!since)
		isp_pid = 0;
	return isp_pid > 0;
}

/* The setters take a non-const pointer; hand them copies. */
static int af_apply(void)
{
	unsigned char w[sizeof(STOCK_AFWINDOW)], f[sizeof(STOCK_AFFILTER)], q[sizeof(STOCK_AFFILTERSQ)];
	int rw, rf, rq;

	memcpy(w, STOCK_AFWINDOW, sizeof(w));
	memcpy(f, STOCK_AFFILTER, sizeof(f));
	memcpy(q, STOCK_AFFILTERSQ, sizeof(q));
	rw = isp.set_window(0, 0, w);
	rf = isp.set_filter(0, 0, f);
	rq = isp.set_filter_sq(0, 0, q);
	logm(LOG_INFO, "stock AF config applied (window %d, filter %d, filter-sq %d)", rw, rf, rq);
	return rw || rf || rq ? -1 : 0;
}

/* An rvd restart recreates the ISP channel with vendor defaults. */
static int af_config_current(void)
{
	static unsigned char w[1024];

	memset(w, 0, sizeof(w));
	return !isp.get_window(0, 0, w) && !memcmp(w, STOCK_AFWINDOW, sizeof(STOCK_AFWINDOW));
}

static int af_values(unsigned int *fva, unsigned int *fvb)
{
	/* GetAFStats writes 7168 bytes (measured by pattern fill), far past the
	 * 400 the 5 x 16 counters below occupy. A smaller buffer is overrun every
	 * frame and zeroes whatever statics follow it. */
	static uint8_t s[8192];
	static const int fields[4] = {0, 1, 3, 4};
	uint64_t a = 0, b = 0;
	int i;

	if (!isp_up() || isp.get_stats(0, 0, s))
		return -1;
	for (i = 0; i < 4; i++) {
		a += u40(s + 5 * (fields[i] * 16 + 0));
		b += u40(s + 5 * (fields[i] * 16 + 1));
	}
	a >>= 9;
	b >>= 9;
	*fva = a > 0xffff ? 0xffff : (unsigned int)a;
	*fvb = b > 0xffff ? 0xffff : (unsigned int)b;
	return 0;
}

/* ---- the feed (af.h) ---------------------------------------------------- */

const char af_opts[] = "d:n:m:";
const char af_usage[] = " [-d day_gpio -n night_gpio] [-m day|night]";

int af_option(int opt, const char *arg)
{
	switch (opt) {
	case 'd': day_gpio = atoi(arg); return 1;
	case 'n': night_gpio = atoi(arg); return 1;
	case 'm': night_mode = !strcmp(arg, "night"); return 1;
	}
	return 0;
}

int af_start(int fd)
{
	unsigned int a, b;
	int i, k;

	if (isp_load()) {
		logm(LOG_ERR, "MI init failed");
		return -1;
	}
	/* Stats exist only once rvd has the ISP channel up. */
	for (i = 0; af_values(&a, &b); i++) {
		if (i == 10)
			logm(LOG_WARNING, "waiting for rvd's ISP channel; no commands are taken until it is up");
		for (k = 0; k < 20; k++) {
			read_pins();
			usleep(50000);
		}
	}
	af_apply();
	handshake(fd);
	return 0;
}

void af_frame(int fd, int hz)
{
	/* The vendor firmware's AF and day/night frame; f[11] and f[13] are set
	 * per frame. */
	static unsigned char f[16] = {0x51, 0x01, 0x04, 0x78, 0x01, 0x0d, 0, 0,
				      0, 0, 0x01, 0, 0x03, 0, 0x00, 0};
	static long frames;
	unsigned int fva, fvb;

	read_pins();
	if (af_values(&fva, &fvb))
		return;
	f[6] = fva >> 8;
	f[7] = fva & 0xff;
	f[8] = fvb >> 8;
	f[9] = fvb & 0xff;
	f[11] = night_mode ? 0x01 : 0x00;	/* day/night -> IR-cut filter */
	f[13] = night_mode ? 0x32 : 0x00;
	sum_tail(f, sizeof(f));
	put(fd, f, sizeof(f));
	if (now_ms() < trace_until)
		logm(LOG_INFO, "t=%ld FVa %u FVb %u", (long)(now_ms() % 100000), fva, fvb);
	else if (verbose && ++frames % (hz * 5) == 0)
		fv_log(fva, fvb);
}

/* An rvd restart recreates the ISP channel with vendor defaults. */
void af_check(void)
{
	if (isp_up() && !af_config_current())
		af_apply();
}

int af_command(const char *cmd)
{
	if (!strcmp(cmd, "trace")) {
		char *secs = strtok(NULL, " \t\r\n");

		trace_until = now_ms() + 1000L * (secs ? atoi(secs) : 10);
		return 1;
	}
	if (!strcmp(cmd, "day") || !strcmp(cmd, "night")) {
		night_mode = cmd[0] == 'n';
		logm(LOG_DEBUG, "%s mode", night_mode ? "night" : "day");
		return 1;
	}
	return 0;
}
