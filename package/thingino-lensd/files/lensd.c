/*
 * lensd -- the daemon of a PTZ head's lens board: a Pelco-D board on a UART
 * (the SigmaStar PTZ modules' FUART, /dev/ttyS2) that takes pan, tilt, zoom,
 * focus and preset commands and keeps its own positions.
 *
 * Commands, one per line on the FIFO (default /run/lensd.cmd):
 *   zoom_in | zoom_out | focus_near | focus_far [ms=N]
 *   left | right | up | down | up_left | up_right | down_left | down_right
 *       [speed 1-10, default 5, the vendor firmware's scale] [ms=N]
 *   rel <pan_ms> <tilt_ms> <pan_speed> <tilt_speed> [settle=N] [gap=N] [id=X] [zoom=+-N zoom_to keys]
 *   zoom_to <0-65535 | +N | -N> [tol=N] [dead=N] [tick=N] [ups=TABLE] [max=N] [settle=N]
 *           [fov=TABLE zstep=X] [id=X]
 *   stop | query | preset_set N | preset_goto N [ms=N] [id=X] | preset_clear N
 *   raw <hex bytes...>
 * and those of the autofocus feed (af.h).
 *
 * A move runs until "stop", for ms=N if given (repeating the same move
 * restarts that clock without resending it), and never past MAX_MOVE_MS.
 * "rel" is a timed move of each axis, + right / up and - left / down, which is
 * what lensctl makes of an ONVIF RelativeMove: the pan leg, a stop, then the
 * tilt leg, and "moving" holds from the first frame to the last stop plus
 * settle ms; with zoom=+-N (an ONVIF RelativeMove's zoom term) a relative
 * zoom_to follows the last leg, and "moving" holds through it (not when the
 * lens is known to stand at that end already). preset_goto ms=N holds
 * "moving" for N ms and stops nothing at the end: the board moves to a preset
 * with no moving flag of its own. With the recall model keys (rbase= rpan=
 * rtilt= rmargin= pdps= tdps= ups=, from the head file) the hold is what the
 * way back takes, when lensd knows the way: the travel since the last finished
 * recall of that preset (the recall section). A recall of the preset the last
 * finished recall reached, with nothing sent since that could move the head,
 * is over at once. id=X comes back as move_id once the command is taken, so a
 * caller can wait for it.
 * zoom_to steers the zoom to a position by the board's zoom readout (the
 * position query), which is what lensctl makes of an ONVIF AbsoluteMove zoom:
 * timed zooms, each followed by one reading (the zoom_to section). "moving"
 * holds from the command until the zoom stands within tol of the target,
 * plus settle ms; after max ms it gives up. An autofocus head refocuses by
 * itself once the zoom stops, from the AF frames.
 * State goes to the status file (default /run/lensd.status), key=value:
 * moving (0/1), motion (the running move or "none"), zoom (0 wide .. 65535
 * tele, from the position query; -1 until the first reply), zoom_step (the
 * board's own 1-30 zoom number; -1 until it first zooms), level (the running
 * move's pan/tilt speed level, 0 for none), move_id.
 *
 *   lensd [-p /dev/ttyS2] [-f /run/lensd.cmd] [-s /run/lensd.status] [-r 25] [-v] [-P]
 *         [the feed's options, af.h]
 *
 * -P (Pelco-D only): a manual-focus head such as the N803-HS5X's, whose board
 * takes commands and needs nothing else. Without -P lensd also runs the
 * autofocus feed (af.h), which a build for a SoC without one refuses.
 */
#include <errno.h>
#include <fcntl.h>
#include <stdarg.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/stat.h>
#include <syslog.h>
#include <termios.h>
#include <time.h>
#include <unistd.h>

#include "af.h"
#include "lensd.h"

int verbose;
static int pelco_only;		/* -P: Pelco-D only; no autofocus feed */

void logm(int prio, const char *fmt, ...)
{
	va_list ap;

	if (prio == LOG_DEBUG && !verbose)
		return;
	va_start(ap, fmt);
	vsyslog(prio, fmt, ap);
	va_end(ap);
	if (verbose) {
		va_start(ap, fmt);
		vfprintf(stderr, fmt, ap);
		fputc('\n', stderr);
		va_end(ap);
	}
}

ms_t now_ms(void)
{
	struct timespec ts;

	clock_gettime(CLOCK_MONOTONIC, &ts);
	return (ms_t)ts.tv_sec * 1000 + ts.tv_nsec / 1000000;
}

/* ---- serial ---------------------------------------------------------- */

static int port_open(const char *dev)
{
	struct termios tio;
	int fd = open(dev, O_RDWR | O_NOCTTY | O_NONBLOCK);

	if (fd < 0)
		return -1;
	memset(&tio, 0, sizeof(tio));
	tio.c_cflag = CREAD | CLOCAL | CS8;
	cfsetispeed(&tio, B57600);
	cfsetospeed(&tio, B57600);
	tio.c_cc[VMIN] = 0;
	tio.c_cc[VTIME] = 0;
	tcsetattr(fd, TCSANOW, &tio);
	tcflush(fd, TCIOFLUSH);
	return fd;
}

void put(int fd, const unsigned char *b, size_t n)
{
	size_t done = 0;
	int tries;

	for (tries = 0; done < n && tries < 50; tries++) {
		ssize_t w = write(fd, b + done, n - done);

		if (w > 0)
			done += (size_t)w;
		else
			usleep(1000);
	}
}

void sum_tail(unsigned char *b, size_t n)
{
	unsigned int s = 0;
	size_t i;

	for (i = 0; i < n - 1; i++)
		s += b[i];
	b[n - 1] = (unsigned char)s;
}

/* Pelco-D, address 1, with the speed bytes the stock comm_server sends: the
 * board ignores a zoom whose speed bytes are both zero. */
static int stops_left;		/* trailing stop frames of a move that has ended */
static ms_t fifo_after;		/* no command is read before then (stop_soon) */
static ms_t next_stop_at;
static int at_preset;		/* the preset a finished recall left the head at, while no frame
				 * that could move it has gone out since (0: none) */
static ms_t chain_t0;		/* a rel's command time, for the zoom_to it chains to */

/* Stock's pan/tilt speed 1..10 (web UI and /cgi-bin/ptz_ctrl, default 5) as
 * the data byte it sends; ONVIF velocity v uses level floor(10v)+1, capped at
 * 10. Zoom has no speed: stock sends 01 01 at every level. */
static const unsigned char pt_speed[10] = {0x01, 0x04, 0x0a, 0x12, 0x19, 0x20, 0x27, 0x2e, 0x35, 0x3f};

/* Where the head is against the preset it last reached. The board reports no
 * pan or tilt, but every frame that turns the head goes out through pelco(),
 * so lensd adds up how long each axis ran at each level since a recall
 * finished (a segment is one frame's run, ended by the next frame). A recall
 * of that preset then holds "moving" for the way back, not the longest one. */
static struct {
	int known;		/* the travel since that recall is known */
	int ref;		/* the preset */
	long pan[10], tilt[10];	/* ms run at each level: + right / up */
	int zoomed;		/* a zoom frame has gone out since */
	long ref_zoom;		/* the zoom read there, standing (-1: not yet) */
} trv;
static struct {
	unsigned char c2, d1, d2;	/* the frame turning the head (c2 0: none) */
	ms_t t0;
} seg;

/* The level a speed byte stands for (turbo 0x40 and up: 10). */
static int level_of(unsigned char b)
{
	int i;

	for (i = 9; i > 0 && b < pt_speed[i]; i--)
		;
	return i;	/* 0-9 */
}

static void seg_close(void)
{
	long el = (long)(now_ms() - seg.t0);

	if (seg.c2 & 0x06)
		trv.pan[level_of(seg.d1)] += seg.c2 & 0x02 ? el : -el;
	if (seg.c2 & 0x18)
		trv.tilt[level_of(seg.d2)] += seg.c2 & 0x08 ? el : -el;
	seg.c2 = 0;
}

/* -v: every Pelco-D frame sent, as rx logs the replies it does not parse */
static void tx_log(const unsigned char *b, size_t n)
{
	char hex[3 * 32 + 1];
	size_t k;

	if (!verbose)
		return;
	for (k = 0; k < n && k < 32; k++)
		sprintf(hex + 3 * k, " %02x", b[k]);
	logm(LOG_DEBUG, "tx%s", hex);
}

/* -X/-Y and the reverse command: the head turns the other way on that axis,
 * for every caller (a camera mounted upside down) */
static int rev_pan, rev_tilt;

/* HEAD_AXIS_REST_MS: an MC800S5's head goes on turning an axis that the next
 * frame leaves out or reverses, through the stop frames between the two (a pan
 * of 52 degrees for 14), unless it rests in between. axis_wait() holds such a
 * frame back until the axis has been stopped this long. The autofocus feed
 * goes on through the wait: it reads ric's pins, whose pulse is 250 ms.
 * 0: no rest. */
static long axis_rest;
static struct {
	unsigned char c2;	/* the axes the last pan/tilt frame turned */
	ms_t stopped;		/* the first stop after it (0: none yet) */
} axis;

static int feed_hz;		/* the autofocus feed's rate (0: none, -P) */
static ms_t feed_next;		/* when the main loop's next round, and its frame, is due */

static void pelco(int fd, unsigned char c1, unsigned char c2, unsigned char d1, unsigned char d2);

static void stop_tick(int fd)
{
	if (stops_left && now_ms() >= next_stop_at) {
		pelco(fd, 0x00, 0x00, 0x00, 0x00);
		stops_left--;
		next_stop_at += 50;
	}
}

static void axis_wait(int fd, unsigned char keeps)
{
	if (!axis_rest || !(axis.c2 & ~keeps))
		return;
	if (!axis.stopped) {	/* it turns still: stop it first */
		pelco(fd, 0x00, 0x00, 0x00, 0x00);
		stops_left = 4;
		next_stop_at = now_ms() + 50;
	}
	while (now_ms() < axis.stopped + axis_rest) {
		if (feed_hz && now_ms() >= feed_next) {
			af_frame(fd, feed_hz);
			feed_next += 1000 / feed_hz;
		}
		stop_tick(fd);
		usleep(2000);
	}
	axis.c2 = 0;
}

static void pelco(int fd, unsigned char c1, unsigned char c2, unsigned char d1, unsigned char d2)
{
	if (!(c2 & 0x01)) {	/* a move frame; c2 bit 0 marks an extended command */
		if (rev_pan && (c2 & 0x06))
			c2 ^= 0x06;
		if (rev_tilt && (c2 & 0x18))
			c2 ^= 0x18;
		if (c1 || c2)
			axis_wait(fd, c1 ? 0 : c2 & 0x1e);
	}
	if (c1 || c2 || d1 || d2) {
		stops_left = 0;	/* a new move: the last one's trailing stops are moot */
		at_preset = 0;	/* and the head may leave the preset (any frame but a stop) */
	}
	seg_close();
	/* not an extended command (those have bit 0 of c2): a zoom frame, a
	 * pan/tilt frame */
	if (!c1 && !(c2 & 0x01) && (c2 & 0x60))
		trv.zoomed = 1;
	if (!c1 && !(c2 & 0x01) && (c2 & 0x1e)) {
		seg.c2 = c2;
		seg.d1 = d1;
		seg.d2 = d2;
		seg.t0 = now_ms();
		axis.c2 = c2 & 0x1e;
		axis.stopped = 0;
	} else if (!c1 && !c2 && !axis.stopped) {
		axis.stopped = now_ms();
	}
	unsigned char f[7] = {0xff, 0x01, c1, c2, d1, d2, 0};

	f[6] = (unsigned char)(f[1] + f[2] + f[3] + f[4] + f[5]);
	tx_log(f, sizeof(f));
	put(fd, f, sizeof(f));
}

/* Answered with 51 01 04 78 90 06 <pan16> <tilt16> <zoom16> <ck>; pan and
 * tilt are always 0 (the head has no position feedback), zoom runs 0x0000 at
 * the wide end to 0xffff at the tele end (a JL12D2 reached ~59500).
 * The answer comes ~0.56-0.6 s after the query and gives the zoom as it is
 * ~0.46 s after it; a query before then restarts that wait, so of queries
 * closer together only the last is answered (a JL12D2, 2026-11-07). */
static const unsigned char query9a[7] = {0xff, 0x01, 0x9a, 0x00, 0x00, 0x00, 0x9b};
static ms_t query_sent;		/* when the last position query went out */

/* HEAD_QUERY=0: a head that never answers the position query gets none */
static int no_query;

static void send_query(int fd)
{
	if (no_query)
		return;
	tx_log(query9a, sizeof(query9a));
	put(fd, query9a, sizeof(query9a));
	query_sent = now_ms();
}

/* stock: a position query, then the stop five times, ~50 ms apart; n of
 * them, blocking (between a rel's legs, and before a move that replaces a
 * running one: a head can keep an axis a later frame leaves out) */
static void stop_n(int fd, int n)
{
	int i;

	send_query(fd);
	usleep(10000);
	for (i = 0; i < n; i++) {
		pelco(fd, 0x00, 0x00, 0x00, 0x00);
		usleep(50000);
	}
}

static void stop_all(int fd)
{
	stop_n(fd, 5);
}

/* The end of a move: the same frames, but only the first blocks; the head
 * stops at it, and the other four go out from motion_tick 50 ms apart. The
 * move counts as over at the first, which tells the caller ~0.25 s sooner
 * (JL12D2, 2026-11-07: a pan-only RelativeMove's IDLE came 0.26 s after its leg
 * plus settle), so Frigate's next decision overlaps the rest. The board keeps
 * the old spacing, though: no command is read from the FIFO until the five
 * frames and the settle are over (main loop), as when stop_all() blocked. A
 * move sooner after the stop moved the head elsewhere on the bench: ~0.1 s
 * after the first frame, back-to-back diagonals drifted 11 deg in five
 * cycles; ~0.2 s after, 1.4-5.9 deg. */
/* A held move (a button on the page, ONVIF ContinuousMove) ends with no
 * position to keep: the next command waits only this long after its stop, not
 * the 250 ms a rel, a preset recall or a zoom_to keeps for the board. A move
 * clears the stop frames still to go (pelco()). */
#define HELD_STOP_GAP_MS 100

static int held_move(const char *verb)
{
	static const char *const held[] = {
		"left", "right", "up", "down", "up_left", "up_right", "down_left", "down_right",
		"zoom_in", "zoom_out", "focus_near", "focus_far",
	};
	unsigned int i;

	for (i = 0; verb && i < sizeof(held) / sizeof(*held); i++)
		if (!strcmp(verb, held[i]))
			return 1;
	return 0;
}

static void stop_soon(int fd)
{
	send_query(fd);
	usleep(10000);
	pelco(fd, 0x00, 0x00, 0x00, 0x00);
	stops_left = 4;
	next_stop_at = now_ms() + 50;
}

/* ---- the head: its calibration, read once at start (-H) ----------------
 *
 * heads/<head>.conf, shell assignments (KEY="v v ..."; lensctl's usage lists
 * the keys). lensd turns the ONVIF values into its own terms itself: a speed
 * 0-1 into a level, a RelativeMove's degrees into leg times, and it adds the
 * zoom and recall keys to a zoom_to or preset_goto that comes without them.
 * A caller then sends what it was given, with no shell arithmetic between. */
static struct {
	int loaded;		/* a head file was read (-H) */
	int pt;			/* FOV and both speed lists: move_rel runs */
	double fov;		/* horizontal FOV at the wide end */
	double pdps[10], tdps[10];
	long pdead[10], pramp[10], tdead[10], tramp[10];
	long settle, preset_ms;
	char vfov[16];		/* the vertical FOV, as written */
	char zfov[256];		/* HEAD_ZOOM_FOV, "zoom:fov" words */
	char zkeys[448];	/* zoom_to's keys, "" without a zoom model */
	char rkeys[448];	/* preset_goto's recall keys, "" without */
} head;

/* ---- state ------------------------------------------------------------- */

/* The longest a move runs without a stop: what a lost Stop (a closed browser
 * tab, a dropped ONVIF request) can cost. Pan has no end stop to save it. */
#define MAX_MOVE_MS 30000
/* The longest the board's own moving flag may hold "moving" once no move of
 * ours runs: a lost "stopped" frame must not leave MoveStatus at MOVING. */
#define BOARD_FLAG_MS 5000
#define MAX_SETTLE_MS 5000
/* The zoom position runs 0 (wide) to 65535 (tele). */
#define ZOOM_MAX 65535
#define ZT_TOL 300		/* units: zoom_to's default (the zoom_to section) */

static const char *status_path = "/run/lensd.status";
static const char zoom_to_verb[] = "zoom_to";
#define RECALL_AGAIN_MS 300	/* the board now and then does not act on a frame; a recall it
				 * did act on is not changed by a second one */
#define ZT_PTS 12		/* points in zoom_to's speed table */
enum { ZT_READ, ZT_PULSE };	/* zoom_to's phases */
static struct {
	const char *verb;	/* the running move, NULL when idle */
	unsigned char d1, d2;
	int level;		/* pan/tilt speed level, 0 for none */
	int zooms;		/* it moves the zoom (zoom_in/out, a recall, a zoom_to pulse) */
	ms_t until;		/* the stop; for a hold, just the end */
	int hold;		/* a preset recall: "moving" until then, no stop */
	long leg2_ms;		/* rel: the tilt leg still to run after the pan leg (0: none) */
	unsigned char lc2, ld2;	/* rel: its direction and speed byte */
	int l2level;
	long settle;		/* rel, zoom_to: "moving" this long after the stop */
	char then[512];		/* rel: the zoom_to to run after its legs ("": none) */
	ms_t t0;		/* when its command came (a rel's, through its zoom) */
	int gap;		/* rel: stop frames between its legs (gap=N, default 5) */
	int preset;		/* a recall (hold): its preset */
	ms_t again;		/* a recall: when its frame goes out a second time (0: sent) */
	struct zt {		/* zoom_to; see the zoom_to section */
		int rel;	/* zoom_to +-N: the target is the zoom plus delta, */
		long delta;	/* read when it starts */
		long target, tol;
		long dead;	/* ms of a zoom command that moves nothing */
		long tick;	/* the board moves the zoom in ticks of this many ms */
		int npts;	/* the speed table: units per ms from pos[i] on */
		long pos[ZT_PTS];
		double ups[ZT_PTS];
		double scale;	/* how far the moves went against the table's prediction */
		int nfov;	/* fov=: the horizontal FOV (deg) at zoom positions */
		long fpos[ZT_PTS];
		double fdeg[ZT_PTS];
		double zstep;	/* zstep=: a +N narrows the view at most this many times */
		int end;	/* the target is an end of the range: zoom into it */
		ms_t start, deadline;
		int phase, dir, moves, stuck, retries, end_move;
		long from;	/* the reading the last move started from */
		long pulse;	/* its length, ms */
		long ticks;	/* the ticks it asked for (0: an end move) */
		double upt;	/* units a tick moved, measured near upt_at (0: none) */
		long upt_at;
		ms_t until;	/* its stop */
		ms_t q_at;	/* when the reading's query went out */
		long seq;	/* zoom_seq when it went out */
	} zt;
} motion;
static ms_t settle_until;	/* a rel's stop plus its settle; 0 when over */
static int board_moving;	/* the board's own flag: 51 01 04 78 88 02 01 xx */
static ms_t flag_since;		/* the flag's rise or the end of our move, the later */
static char move_id[16];	/* the id= of the last command that had one */
static long zoom_pos = -1;
static long zoom_seq;		/* position replies so far */
static ms_t zoom_at;		/* when the last one came */
static ms_t zoom_still_at;	/* when the zoom last stopped (or will have) */
static int zoom_fresh;		/* zoom_pos was read with the zoom standing still since */
static long tele_end = -1;	/* the tele end, once a zoom_to has run into it */
static ms_t query_at[2];	/* position queries after a zoom ends (0: none) */
static int zoom_report = -1;

static void status_write(void)
{
	char tmp[128];
	FILE *f;

	snprintf(tmp, sizeof(tmp), "%s.tmp", status_path);
	f = fopen(tmp, "w");
	if (!f)
		return;
	fprintf(f, "moving=%d\nmotion=%s\nzoom=%ld\nzoom_step=%d\nlevel=%d\nmove_id=%s\nreverse_pan=%d\nreverse_tilt=%d\n",
		motion.verb || settle_until || board_moving, motion.verb ? motion.verb : "none", zoom_pos,
		zoom_report, motion.verb ? motion.level : 0, move_id, rev_pan, rev_tilt);
	fclose(f);
	rename(tmp, status_path);
}

/* id=X, kept to [0-9a-z-] so the status file stays one key=value a line */
static void set_move_id(const char *id)
{
	size_t i;

	for (i = 0; id[i] && i < sizeof(move_id) - 1; i++)
		move_id[i] = ((id[i] >= '0' && id[i] <= '9') || (id[i] >= 'a' && id[i] <= 'z') || id[i] == '-') ? id[i]
														: '_';
	move_id[i] = 0;
}

/* ---- lens board replies ---------------------------------------------- */

static unsigned char rx[512];
static size_t rx_len;

/* Frames are 51 01 04 78 <type> <len> <payload...> <ck>. While zooming the
 * board sends type 01 with payload 0b 1a <digits...> 21 26 26 26: one digit
 * (len 07) or two (len 08), up to "3 0" at the tele end, where the stock
 * firmware's on-screen zoom reads 30x. It is the board's own zoom scale, not
 * optical magnification (the tele end measures ~13.4x the wide end), and how
 * stock maps it for its overlay is not yet known -- so it is kept raw. Type 88
 * (payload 01 02 moving, 01 00 stopped) is the board's motion flag, type 90
 * the answer to the position query. */
static void rx_parse(void)
{
	size_t i = 0;

	while (rx_len - i >= 7) {
		size_t n;

		if (memcmp(rx + i, "\x51\x01\x04\x78", 4)) {
			i++;
			continue;
		}
		n = 6 + rx[i + 5] + 1;
		if (n > 32) {
			i++;
			continue;
		}
		if (rx_len - i < n)
			break;
		{
			unsigned int s = 0;
			size_t k;

			for (k = 0; k < n - 1; k++)
				s += rx[i + k];
			if ((unsigned char)s != rx[i + n - 1]) {
				i++;	/* not a frame boundary after all */
				continue;
			}
		}
		if (rx[i + 4] == 0x01 && (rx[i + 5] == 0x07 || rx[i + 5] == 0x08) &&
		    rx[i + 6] == 0x0b && rx[i + 7] == 0x1a && rx[i + 8] <= 9 &&
		    (rx[i + 5] == 0x07 || rx[i + 9] <= 9)) {
			int z = rx[i + 5] == 0x08 ? rx[i + 8] * 10 + rx[i + 9] : rx[i + 8];

			if (z != zoom_report) {
				logm(LOG_DEBUG, "zoom report %d", z);
				zoom_report = z;
				status_write();
			}
		} else if (rx[i + 4] == 0x88 && rx[i + 5] == 0x02) {
			int m = rx[i + 7] != 0;

			if (m != board_moving) {
				board_moving = m;
				if (m)
					flag_since = now_ms();
				status_write();
			}
		} else if (rx[i + 4] == 0x90 && rx[i + 5] == 0x06) {
			long z = (long)rx[i + 10] << 8 | rx[i + 11];

			zoom_seq++;
			zoom_at = now_ms();
			/* asked once the zoom stood still: good until it moves again */
			if (!(motion.verb && motion.zooms) && query_sent >= zoom_still_at) {
				zoom_fresh = 1;
				if (trv.known && trv.ref_zoom < 0)
					trv.ref_zoom = z;	/* the zoom at the preset */
			}
			logm(LOG_DEBUG, "position reply %ld ms after the query: zoom %ld%s", (long)(zoom_at - query_sent), z,
			     zoom_fresh ? "" : " (moving)");
			if (z != zoom_pos) {
				zoom_pos = z;
				status_write();
			}
		} else if (verbose) {
			char hex[3 * 32 + 1];
			size_t k;

			for (k = 0; k < n; k++)
				sprintf(hex + 3 * k, " %02x", rx[i + k]);
			logm(LOG_DEBUG, "rx%s", hex);
		}
		i += n;
	}
	memmove(rx, rx + i, rx_len - i);
	rx_len -= i;
}

static void rx_drain(int fd)
{
	ssize_t n;

	while (rx_len < sizeof(rx) && (n = read(fd, rx + rx_len, sizeof(rx) - rx_len)) > 0)
		rx_len += (size_t)n;
	if (rx_len == sizeof(rx))
		rx_len = 0;
	rx_parse();
}

/* ---- commands ---------------------------------------------------------- */

/* The move is over (stopped, or a hold ran out). A rel's settle keeps
 * "moving" a little past the stop, and the board's flag gets BOARD_FLAG_MS
 * from now to come down. */
static void move_end(void)
{
	int zoomed = motion.zooms;

	if (motion.verb && motion.t0)
		logm(LOG_DEBUG, "%s over %ld ms after its command (+%ld ms settle)", motion.verb, (long)(now_ms() - motion.t0),
		     motion.settle);

	settle_until = motion.settle > 0 ? now_ms() + motion.settle : 0;
	memset(&motion, 0, sizeof(motion));
	flag_since = now_ms();
	/* A zoom or a recall moved the zoom, and stop_all() asked for it
	 * before the stop: ask again once it stands still, so GetStatus (and
	 * the next zoom_to) has it. The second is in case the first is lost. */
	if (zoomed)
		zoom_still_at = flag_since;
	if (!zoom_fresh) {
		query_at[0] = flag_since + 100;
		query_at[1] = flag_since + 1500;
	}
	status_write();
}

/* A move of the zoom begins: the reading is stale until it is read again. */
static void zoom_moves(void)
{
	motion.zooms = 1;
	zoom_fresh = 0;
}

/* A zoom_to being replaced by another move: its zoom may still be running,
 * and the board can keep an axis that a later frame leaves out. */
static void zt_cancel(int fd);

static void move_stop(int fd)
{
	long gap = held_move(motion.verb) ? HELD_STOP_GAP_MS : 250 + motion.settle;

	stop_soon(fd);
	fifo_after = now_ms() + gap;
	move_end();
}

/* Repeating the running move only pushes its deadline out: resending the
 * frame would restart the board's ramp and stutter a held button. */
static void move(int fd, const char *verb, unsigned char c1, unsigned char c2, unsigned char d1, unsigned char d2,
		 int level, long ms)
{
	if (ms <= 0 || ms > MAX_MOVE_MS)
		ms = MAX_MOVE_MS;
	if (!motion.verb || strcmp(motion.verb, verb) || motion.d1 != d1 || motion.d2 != d2) {
		zt_cancel(fd);
		memset(&motion, 0, sizeof(motion));
		motion.verb = verb;
		motion.t0 = now_ms();
		motion.d1 = d1;
		motion.d2 = d2;
		motion.level = level;
		if (c2 == 0x20 || c2 == 0x40)	/* zoom in / out */
			zoom_moves();
		settle_until = 0;
		status_write();
		pelco(fd, c1, c2, d1, d2);	/* may wait (axis_wait) */
	}
	motion.until = now_ms() + ms;
}

static int clampi(int v, int lo, int hi)
{
	return v < lo ? lo : v > hi ? hi : v;
}

static long clampl(long v, long lo, long hi)
{
	return v < lo ? lo : v > hi ? hi : v;
}

/* rel <pan_ms> <tilt_ms> <pan_speed> <tilt_speed> [settle=N] [id=X]: the pan
 * leg, a full stop, then the tilt leg, each a timed single-axis move; the stop
 * ends the second. lensctl has turned the ONVIF distances into these times
 * from the head's measured speeds, which are single-axis ones. The legs run
 * one after the other because a head can latch an axis: a JL12D2 head kept
 * tilting when a frame dropped tilt, even right after a stop frame, and a
 * diagonal turns each axis slower than it turns alone. */
static void leg_start(int fd, unsigned char c2, unsigned char d1, unsigned char d2, long ms)
{
	pelco(fd, 0x00, c2, d1, d2);
	motion.d1 = d1;
	motion.d2 = d2;
	motion.until = now_ms() + ms;
}

static void command(int fd, char *line);

/* A preset recall is under way (its hold): the head travels to the preset
 * and the board reports no position, so a relative move now would abandon
 * the recall wherever the head is, and its distances come from a frame taken
 * on the way. Frigate sends just that: a new track's first RelativeMove while
 * it returns home (a JL12D2, 2026-11-07 20:31). Such a move (rel, zoom_to)
 * is dropped; "moving" holds to the end of the recall, and the caller aims
 * again from home. A continuous move or a stop still ends a recall. */
static int recall_running(const char *what)
{
	if (!(motion.verb && motion.hold))
		return 0;
	logm(LOG_INFO, "%s during a preset recall: dropped (%ld ms of the recall left)", what,
	     (long)(motion.until - now_ms()));
	status_write();	/* the caller still sees its id */
	return 1;
}

/* Would a zoom term of delta move the zoom? Not when the zoom is known (read
 * standing still) and the change would end within tol of where it stands: a
 * zoom out at the wide end, a zoom in at the tele end. Frigate's relative
 * zooming starts a track with such a term (a zoom out with the lens wide, on
 * all three tracks of a JL12D2 walk, 2026-11-08), and running it cost the move a
 * blocking stop and the zoom's settle: 0.46-0.56 s over Frigate's prediction,
 * against 0.21 s for the plain moves. An unknown zoom: zoom_to reads it. */
static int zoom_term_moves(long delta, long tol)
{
	long target;

	if (!zoom_fresh || zoom_pos < 0)
		return 1;
	if (delta > 0 && tele_end >= 0 && zoom_pos >= tele_end - tol)
		return 0;	/* at the tele end a zoom_to found */
	target = clampl(zoom_pos + delta, 0, ZOOM_MAX);
	if (target <= tol)
		target = 0;
	else if (target >= ZOOM_MAX - tol)
		target = ZOOM_MAX;
	return (target > zoom_pos ? target - zoom_pos : zoom_pos - target) > tol;
}

/* zoom=+-N: the zoom term, then zoom_to's own keys (ups=, dead=, ...) for
 * the zoom_to that follows the legs. */
static void rel_move(int fd)
{
	long pan = 0, tilt = 0, settle = 0, ap, at, ztol = ZT_TOL;
	int pl = 10, tl = 10, n = 0, gap = 5;
	unsigned char pc2, tc2, pd, td;
	char *arg, zoom[16] = "", zkeys[sizeof(motion.then)] = "", then[sizeof(motion.then)] = "";
	size_t zl = 0;

	while ((arg = strtok(NULL, " \t\r\n"))) {
		if (!strncmp(arg, "settle=", 7))
			settle = atol(arg + 7);
		else if (!strncmp(arg, "id=", 3))
			set_move_id(arg + 3);
		else if (!strncmp(arg, "gap=", 4))
			gap = atoi(arg + 4);
		else if (!strncmp(arg, "zoom=", 5))
			snprintf(zoom, sizeof(zoom), "%s", arg + 5);
		else if (strchr(arg, '=')) {	/* zoom_to's keys */
			if (!strncmp(arg, "tol=", 4))
				ztol = clampl(atol(arg + 4), 10, 5000);
			zl += snprintf(zkeys + zl, zl < sizeof(zkeys) ? sizeof(zkeys) - zl : 0, " %s", arg);
		}
		else
			switch (n++) {
			case 0: pan = atol(arg); break;
			case 1: tilt = atol(arg); break;
			case 2: pl = atoi(arg); break;
			case 3: tl = atoi(arg); break;
			}
	}
	pl = clampi(pl, 1, 10);
	tl = clampi(tl, 1, 10);
	ap = pan < 0 ? -pan : pan;
	at = tilt < 0 ? -tilt : tilt;
	if (ap > MAX_MOVE_MS)
		ap = MAX_MOVE_MS;
	if (at > MAX_MOVE_MS)
		at = MAX_MOVE_MS;
	if (settle < 0 || settle > MAX_SETTLE_MS)
		settle = settle < 0 ? 0 : MAX_SETTLE_MS;
	if (recall_running("rel"))
		return;
	if (zoom[0] && atol(zoom) && !zoom_term_moves(atol(zoom), ztol)) {
		logm(LOG_DEBUG, "rel: zoom %s from %ld moves nothing: dropped", zoom, zoom_pos);
		zoom[0] = 0;
	}
	if (zoom[0] && atol(zoom) &&
	    (zl >= sizeof(zkeys) ||
	     (size_t)snprintf(then, sizeof(then), "zoom_to %s%s settle=%ld", zoom, zkeys, settle) >= sizeof(then))) {
		logm(LOG_WARNING, "rel: zoom term too long, dropped");
		then[0] = 0;
	}
	if (!ap && !at) {
		if (then[0])
			command(fd, then);	/* a zoom only */
		else
			status_write();	/* nothing to do; the caller still sees its id */
		return;
	}
	pc2 = ap ? (pan > 0 ? 0x02 : 0x04) : 0;	/* right / left */
	tc2 = at ? (tilt > 0 ? 0x08 : 0x10) : 0;	/* up / down */
	pd = ap ? pt_speed[pl - 1] : 0;
	td = at ? pt_speed[tl - 1] : 0;
	zt_cancel(fd);
	memset(&motion, 0, sizeof(motion));
	motion.verb = "rel";
	motion.t0 = now_ms();
	motion.level = ap ? pl : tl;
	settle_until = 0;
	status_write();	/* "moving" and the id, before anything blocks */
	if (ap) {
		leg_start(fd, pc2, pd, 0x00, ap);
		if (at) {	/* the tilt leg once the pan leg has stopped */
			motion.leg2_ms = at;
			motion.lc2 = tc2;
			motion.ld2 = td;
			motion.l2level = tl;
		}
	} else {
		leg_start(fd, tc2, 0x00, td, at);
	}
	motion.settle = settle;
	motion.gap = clampi(gap, 1, 5);
	memcpy(motion.then, then, sizeof(then));
	logm(LOG_DEBUG, "rel pan %ld ms (level %d) tilt %ld ms (level %d) settle %ld%s%s", pan, pl, tilt, tl, settle,
	     then[0] ? ", then zoom " : "", then[0] ? zoom : "");
}

/* ---- zoom_to: the zoom to a position, by its readout --------------------
 *
 * The zoom cannot be watched while it moves: the board answers the position
 * query ~0.6 s late, and a query before then restarts that wait. So each move
 * is a timed zoom from a model, then one reading once the zoom stands still:
 *   PULSE  zoom in or out for dead + the time the speed table gives for the
 *          distance (the zoom is slower toward tele), scaled by how far the
 *          moves of this zoom_to went against their prediction; a target at
 *          an end of the range is overshot into the end, where the board
 *          stops;
 *   READ   one query at the stop, which the board answers with the zoom as
 *          it is ~0.46 s later, after its run-on; within tol is done, else
 *          the next pulse.
 * Measured on a JL12D2 (2026-11-07): the board moves the zoom in ticks of
 * 50 ms, so a zoom command moves ~52 units plus a whole number of ticks
 * (~1012 units each at 20.2 units/ms): dead + k ticks of command moves k
 * ticks, give or take one at the edges; now and then it runs one or two stop
 * frames long, or the board ignores it. The pulse is a whole number of
 * ticks, the reading after it catches the rest, and a target within half
 * a tick (or tol, the more) is as near as the board gets.
 * A reading taken while the zoom stood still is kept (zoom_fresh), so a
 * zoom_to straight after another starts with its pulse. Gives up after
 * ZT_MAX_MOVES, three moves that went nowhere, no readout, or max ms. An end
 * move that went somewhere is at the end; the tele end found so is kept
 * (tele_end): a head may stop short of 65535.
 */

/* Defaults; lensctl passes the head's (heads/<head>.conf, HEAD_ZOOM_*). */
#define ZT_DEAD_MS 130
#define ZT_TICK_MS 50
#define ZT_UPS 20000		/* units per second */
#define ZT_MAX_MS 16000	/* two full zooms: a board now and then ignores a command */
/* No answer to a query this long: ask again, once. Answers come 0.54-0.6 s
 * after the query; now and then one never comes (JL12D2, 2026-11-07 20:48:08,
 * after a 2.7 s zoom), and the wait is then all lost. */
#define ZT_REPLY_MS 800
#define ZT_MAX_MOVES 6
#define ZT_MAX_PULSE_MS 7000
#define ZT_MOVED_MIN 30		/* a move of less went nowhere */

static void zoom_cmd(int fd, int dir)
{
	pelco(fd, 0x00, dir > 0 ? 0x20 : 0x40, 0x01, 0x01);	/* in (tele) / out (wide) */
}

/* Two stop frames: the board now and then takes the second (a later stop)
 * or none. */
static void zoom_halt(int fd)
{
	pelco(fd, 0x00, 0x00, 0x00, 0x00);
	usleep(10000);
	pelco(fd, 0x00, 0x00, 0x00, 0x00);
}

static void zt_cancel(int fd)
{
	if (motion.verb == zoom_to_verb && motion.zt.phase == ZT_PULSE) {
		zoom_halt(fd);
		zoom_still_at = now_ms();
	}
}


/* ups=<units per second> or ups=<pos>:<ups>,<pos>:<ups>,... (pos rising):
 * the speed from each pos on, interpolated between them. */
static void zt_table(struct zt *z, const char *s)
{
	z->npts = 0;
	while (*s && z->npts < ZT_PTS) {
		char *e;
		long a = strtol(s, &e, 10), b;

		if (e == s)
			break;
		if (*e == ':') {
			s = e + 1;
			b = strtol(s, &e, 10);
			if (e == s)
				break;
		} else {
			b = a;
			a = 0;
		}
		if (b < 500 || b > 200000 || (z->npts && a <= z->pos[z->npts - 1]))
			break;
		z->pos[z->npts] = a;
		z->ups[z->npts++] = b / 1000.0;
		s = *e == ',' ? e + 1 : e;
	}
	if (!z->npts) {
		z->pos[0] = 0;
		z->ups[0] = ZT_UPS / 1000.0;
		z->npts = 1;
	}
}

static double zt_speed(const struct zt *z, long p)
{
	int i;

	for (i = 1; i < z->npts; i++)
		if (p <= z->pos[i])
			return p <= z->pos[i - 1] ? z->ups[i - 1]
						  : z->ups[i - 1] + (z->ups[i] - z->ups[i - 1]) *
									(p - z->pos[i - 1]) / (z->pos[i] - z->pos[i - 1]);
	return z->ups[z->npts - 1];
}

/* ms of zooming from a to b (past the dead time), by the table */
static double zt_time(const struct zt *z, long a, long b)
{
	long lo = a < b ? a : b, hi = a < b ? b : a, p, step;
	double t = 0;

	for (p = lo; p < hi; p += step) {
		step = hi - p < 256 ? hi - p : 256;
		t += step / zt_speed(z, p + step / 2);
	}
	return t;
}

/* fov=<pos>:<deg>,... (pos rising, deg falling): the head's FOV along the
 * zoom (HEAD_ZOOM_FOV). Anything else leaves no table, and no cap. */
static void zt_fov(struct zt *z, const char *s)
{
	z->nfov = 0;
	while (*s && z->nfov < ZT_PTS) {
		char *e;
		long a = strtol(s, &e, 10);
		double d;

		if (e == s || *e != ':')
			break;
		s = e + 1;
		d = strtod(s, &e);
		if (e == s || d <= 0 || (z->nfov && (a <= z->fpos[z->nfov - 1] || d >= z->fdeg[z->nfov - 1])))
			break;
		z->fpos[z->nfov] = a;
		z->fdeg[z->nfov++] = d;
		s = *e == ',' ? e + 1 : e;
	}
	if (z->nfov < 2)
		z->nfov = 0;
}

static double fov_at(const struct zt *z, long p)
{
	int i;

	if (p <= z->fpos[0])
		return z->fdeg[0];
	for (i = 1; i < z->nfov; i++)
		if (p <= z->fpos[i])
			return z->fdeg[i - 1] + (z->fdeg[i] - z->fdeg[i - 1]) * (p - z->fpos[i - 1]) /
							 (double)(z->fpos[i] - z->fpos[i - 1]);
	return z->fdeg[z->nfov - 1];
}

/* The zoom where the FOV is f; past the table's narrowest: the tele end. */
static long zoom_for_fov(const struct zt *z, double f)
{
	int i;

	if (f >= z->fdeg[0])
		return z->fpos[0];
	for (i = 1; i < z->nfov; i++)
		if (f >= z->fdeg[i])
			return z->fpos[i - 1] + (long)((z->fpos[i] - z->fpos[i - 1]) * (z->fdeg[i - 1] - f) /
						       (z->fdeg[i - 1] - z->fdeg[i]));
	return ZOOM_MAX;
}

/* A relative zoom in (an ONVIF RelativeMove's zoom term) narrows the view at
 * most zstep times. Frigate's relative zooming asks for 2/(r+1) of the range,
 * r being how far its area test is under the limit: most of the range just
 * under it (r ~1.05: ~0.97), so one move went from 48 deg toward ~5 and lost
 * the walker (a JL12D2, 2026-11-07, zoom_factor 0.5). Capped, it closes in
 * over a few moves: Frigate reads the zoom after each and asks again while the
 * subject is still small. Zooming out is never capped. */
static long zt_cap(const struct zt *z, long from, long to)
{
	long cap;

	if (to <= from || z->zstep <= 1.0 || !z->nfov)
		return to;
	cap = zoom_for_fov(z, fov_at(z, from) / z->zstep);
	if (to <= cap)
		return to;
	logm(LOG_INFO, "zoom_to +%ld from %ld: capped at %ld (the view %.1f to %.1f deg, at most %.2fx)", to - from, from,
	     cap, fov_at(z, from), fov_at(z, cap), z->zstep);
	return cap;
}

/* An end of the range is zoomed into rather than stopped short of. */
static void zt_target(struct zt *z, long target)
{
	z->end = target <= z->tol || target >= ZOOM_MAX - z->tol;
	z->target = z->end ? (target <= z->tol ? 0 : ZOOM_MAX) : target;
}

/* Over, the zoom standing still: on target, or given up. */
static void zt_done(const char *why, int ok)
{
	logm(ok ? LOG_DEBUG : LOG_WARNING, "zoom_to %ld: %s at %ld, %ld ms, %d moves (scale %.2f)", motion.zt.target,
	     why, zoom_pos, (long)(now_ms() - motion.zt.start), motion.zt.moves, motion.zt.scale);
	move_end();
}

/* Read the zoom: one query; the answer ends the READ phase. */
static void zt_read(int fd)
{
	motion.zt.phase = ZT_READ;
	motion.zt.seq = zoom_seq;
	send_query(fd);
	motion.zt.q_at = query_sent;
}

/* The zoom stands still at zoom_pos: learn from the move that brought it
 * here, then stop or make the next one. */
static void zt_decide(int fd)
{
	struct zt *z = &motion.zt;
	long err, dist, goal, near;
	int dir;
	double ms;

	if (z->rel) {	/* zoom_to +-N: from the zoom as it stands */
		zt_target(z, zt_cap(z, zoom_pos, clampl(zoom_pos + z->delta, 0, ZOOM_MAX)));
		z->rel = 0;
		logm(LOG_DEBUG, "zoom_to %+ld from %ld: to %ld", z->delta, zoom_pos, z->target);
	}
	err = z->target - zoom_pos;
	dist = err < 0 ? -err : err;
	dir = err > 0 ? 1 : -1;
	/* as near as the board gets: half a tick of zoom here, give or take
	 * the ~52-unit start of every move */
	near = (long)(zt_speed(z, zoom_pos) * z->tick / 2) + 60;

	if (z->moves) {
		long moved = (zoom_pos - z->from) * z->dir, pred = (z->target - z->from) * z->dir;

		logm(LOG_DEBUG, "zt move %d: %s %ld ms from %ld: moved %ld of %ld", z->moves, z->dir > 0 ? "in" : "out",
		     z->pulse, z->from, moved, pred);
		if (moved < ZT_MOVED_MIN) {
			z->stuck++;
		} else {
			z->stuck = 0;
			/* what a tick moved here, for the next short move: a table
			 * that is off here would make every short move overshoot */
			if (z->ticks >= 1 && moved > 52 + 20) {
				z->upt = (double)(moved - 52) / z->ticks;
				z->upt_at = (z->from + zoom_pos) / 2;
			}
			/* the table's error, from a move long enough that a tick
			 * more or less does not swamp it */
			if (!z->end_move && pred >= 5000)
				z->scale = z->scale * (1.0 + (double)moved / pred) / 2;
			if (z->scale < 0.5)
				z->scale = 0.5;
			if (z->scale > 2.0)
				z->scale = 2.0;
		}
	}
	/* an end is always reached exactly: zoom into it */
	if (dist <= z->tol || (!z->end && dist <= near)) {
		zt_done("on target", 1);
		return;
	}
	/* an end move that went somewhere got there: it overshoots */
	if (z->moves && dir == z->dir && z->end_move && !z->stuck) {
		if (dir > 0)
			tele_end = zoom_pos;
		zt_done("at the end of the range", 1);
		return;
	}
	if (z->stuck >= 3) {
		zt_done("gave up: three moves went nowhere", 0);
		return;
	}
	if (z->moves >= ZT_MAX_MOVES) {
		zt_done("gave up: too many moves", 0);
		return;
	}
	if (dir > 0 && tele_end >= 0 && zoom_pos >= tele_end - z->tol && z->target > zoom_pos) {
		zt_done("at the tele end", 1);	/* found by an earlier zoom_to */
		return;
	}
	z->moves++;
	z->dir = dir;
	z->from = zoom_pos;
	z->end_move = z->end || (dir > 0 && tele_end >= 0 && z->target >= tele_end - z->tol);
	goal = z->end_move ? (dir > 0 ? ZOOM_MAX : 0) : z->target;
	ms = zt_time(z, zoom_pos, goal) / z->scale;
	z->ticks = 0;
	if (z->end_move) {
		ms = ms * 1.3 + 200;
	} else {
		/* whole ticks: dead + k ticks is the middle of the command
		 * lengths that move k ticks; near the last move, as many as its
		 * ticks went */
		long k = z->upt > 0 && labs(zoom_pos - z->upt_at) < 8000 ? (long)((dist - 52) / z->upt + 0.5)
									   : (long)(ms / z->tick + 0.5);

		z->ticks = k < 1 ? 1 : k;
		ms = (double)z->ticks * z->tick;
	}
	z->pulse = clampl(z->dead + (long)(ms + 0.5), 1, ZT_MAX_PULSE_MS);
	z->phase = ZT_PULSE;
	zoom_moves();
	zoom_cmd(fd, dir);	/* may wait (axis_wait), so its time counts from here */
	z->until = now_ms() + z->pulse;
	logm(LOG_DEBUG, "zt move %d: %s %ld ms from %ld toward %ld%s", z->moves, dir > 0 ? "in" : "out", z->pulse,
	     zoom_pos, z->target, z->end_move ? " (into the end)" : "");
}

static void zt_tick(int fd)
{
	struct zt *z = &motion.zt;
	ms_t t = now_ms();

	if (t >= z->deadline) {
		logm(LOG_WARNING, "zoom_to %ld: timed out at %ld after %d moves", z->target, zoom_pos, z->moves);
		move_stop(fd);
		return;
	}
	if (z->phase == ZT_PULSE) {
		if (t >= z->until) {
			zoom_halt(fd);
			motion.zooms = 0;
			zoom_still_at = now_ms();
			zt_read(fd);	/* answered once the run-on is over */
		}
		return;
	}
	/* READ: an answer to this query (they come >0.5 s after it) */
	if (zoom_seq != z->seq && zoom_at >= z->q_at + 300) {
		zt_decide(fd);
	} else if (t - z->q_at > ZT_REPLY_MS) {
		if (z->retries++) {
			logm(LOG_WARNING, "zoom_to %ld: no zoom readout from the board", z->target);
			move_stop(fd);
		} else {
			logm(LOG_DEBUG, "zt: no answer %ld ms after the query, asking again", (long)(t - z->q_at));
			zt_read(fd);
		}
	}
}

/* zoom_to <0-65535 | +N | -N> [tol=N] [dead=N] [tick=N] [ups=TABLE] [max=N] [settle=N] [id=X]:
 * +N/-N is relative to the zoom when it starts (read first if it is not
 * known at rest); dead, tick, max and settle in ms; ups see zt_table(). */
static void zoom_to(int fd)
{
	long target = -1, tol = ZT_TOL, dead = ZT_DEAD_MS, tick = ZT_TICK_MS, max = ZT_MAX_MS, settle = 0;
	ms_t t;
	long delta = 0;
	const char *ups = "", *fov = "";
	double zstep = 0;
	int busy = motion.verb != NULL, rel = 0;
	struct zt *z = &motion.zt;
	char *arg;

	while ((arg = strtok(NULL, " \t\r\n"))) {
		if (!strncmp(arg, "tol=", 4))
			tol = atol(arg + 4);
		else if (!strncmp(arg, "dead=", 5))
			dead = atol(arg + 5);
		else if (!strncmp(arg, "tick=", 5))
			tick = atol(arg + 5);
		else if (!strncmp(arg, "ups=", 4))
			ups = arg + 4;
		else if (!strncmp(arg, "max=", 4))
			max = atol(arg + 4);
		else if (!strncmp(arg, "settle=", 7))
			settle = atol(arg + 7);
		else if (!strncmp(arg, "fov=", 4))
			fov = arg + 4;
		else if (!strncmp(arg, "zstep=", 6))
			zstep = strtod(arg + 6, NULL);
		else if (!strncmp(arg, "id=", 3))
			set_move_id(arg + 3);
		else if (strchr(arg, '='))
			;	/* a key of a newer lensctl: ignored */
		else if (arg[0] == '+' || arg[0] == '-')
			rel = 1, delta = atol(arg);
		else	/* ONVIF's AbsoluteMove sends it as a float */
			target = strtod(arg, NULL) >= -0.5 ? (long)(strtod(arg, NULL) + 0.5) : -1;
	}
	if (!*ups && head.loaded) {
		logm(LOG_WARNING, "zoom_to: the head file has no zoom model (HEAD_ZOOM_UPS)");
		status_write();	/* the caller still sees its id */
		return;
	}
	if (rel ? delta < -ZOOM_MAX || delta > ZOOM_MAX : target < 0 || target > ZOOM_MAX) {
		logm(LOG_WARNING, "zoom_to: a position 0-%d or a change of at most that expected", ZOOM_MAX);
		status_write();	/* the caller still sees its id */
		return;
	}
	if (rel && !delta) {
		status_write();	/* nothing to do */
		return;
	}
	if (recall_running("zoom_to"))
		return;
	zt_cancel(fd);
	memset(&motion, 0, sizeof(motion));
	motion.verb = zoom_to_verb;
	motion.t0 = chain_t0 ? chain_t0 : now_ms();	/* a rel's: timed from its command */
	motion.settle = clampl(settle, 0, MAX_SETTLE_MS);
	z->tol = clampl(tol, 10, 5000);
	z->dead = clampl(dead, 0, 1000);
	z->tick = clampl(tick, 1, 500);
	zt_table(z, ups);
	zt_fov(z, fov);
	z->zstep = zstep;
	z->scale = 1.0;
	z->rel = rel;
	z->delta = delta;
	if (!rel)
		zt_target(z, target);
	t = now_ms();
	z->start = t;
	z->deadline = t + clampl(max, 1000, MAX_MOVE_MS);
	query_at[0] = query_at[1] = 0;	/* zoom_to reads the zoom itself */
	settle_until = 0;
	status_write();	/* "moving" and the id, before anything blocks */
	logm(LOG_DEBUG, "zoom_to %s%ld from %ld%s: tol %ld dead %ld tick %ld, %d speed points", rel && delta > 0 ? "+" : "",
	     rel ? delta : z->target, zoom_pos, zoom_fresh && !busy ? "" : " (to be read)", z->tol, z->dead, z->tick,
	     z->npts);
	if (busy) {
		stop_all(fd);	/* the move it replaces */
		zoom_still_at = now_ms();
	}
	if (zoom_fresh && !busy && zoom_pos >= 0)
		zt_decide(fd);
	else
		zt_read(fd);
}

/* The time-driven part of a move: a rel's second leg and its stop, the end
 * of a hold or a settle, and a board flag that never came down. Called every
 * few ms, so a timed move ends within ~2 ms of its time, not a frame. */
static void motion_tick(int fd)
{
	ms_t t = now_ms();
	int i;

	if (motion.hold && motion.again && t >= motion.again) {
		motion.again = 0;
		pelco(fd, 0x00, 0x07, 0x00, (unsigned char)motion.preset);
	}
	if (motion.verb == zoom_to_verb) {
		zt_tick(fd);
	} else if (motion.verb && motion.leg2_ms && t >= motion.until) {
		stop_n(fd, motion.gap);	/* the first leg's full stop, then the second leg */
		motion.level = motion.l2level;
		leg_start(fd, motion.lc2, 0x00, motion.ld2, motion.leg2_ms);
		motion.leg2_ms = 0;
		status_write();
	} else if (motion.verb && t >= motion.until) {
		logm(LOG_DEBUG, "%s %s", motion.verb, motion.hold ? "hold over" : "timed out");
		if (motion.hold) {
			int p = motion.preset;

			move_end();
			at_preset = p;	/* the head is there now */
			axis.c2 = 0;	/* and stands */
			memset(&trv, 0, sizeof(trv));
			trv.known = 1;
			trv.ref = p;
			trv.ref_zoom = -1;
		} else if (motion.then[0]) {
			char then[sizeof(motion.then)];

			/* the last leg's stop, then the zoom; "moving" holds */
			ms_t t0 = motion.t0;

			memcpy(then, motion.then, sizeof(then));
			stop_all(fd);
			memset(&motion, 0, sizeof(motion));
			chain_t0 = t0;
			command(fd, then);
			chain_t0 = 0;
		} else {
			move_stop(fd);
		}
	}
	stop_tick(fd);
	if (settle_until && now_ms() >= settle_until) {
		settle_until = 0;
		status_write();
	}
	for (i = 0; i < 2; i++)
		if (query_at[i] && now_ms() >= query_at[i]) {
			query_at[i] = 0;
			if (!motion.verb)	/* a running move queries at its own end */
				send_query(fd);
		}
	if (board_moving && !motion.verb && now_ms() - flag_since > BOARD_FLAG_MS) {
		logm(LOG_WARNING, "board moving flag still up %d ms after the move: cleared", BOARD_FLAG_MS);
		board_moving = 0;
		status_write();
	}
}

/* ---- recall: how long the way back to a preset takes -------------------
 *
 * The board turns every axis at once on a recall (a JL12D2, 2026-11-08,
 * timed on the video: pan 1500 ms away + zoom 30000 or + tilt 1000 ms came
 * back in the time of the pan alone), at its own speeds: ~0.4 s to start,
 * then the pan at ~24 deg/s, the tilt at ~18, the zoom about as zoom_to's
 * table has it. So a recall takes rbase + the slowest axis's way back +
 * rmargin (at least rmin), the way back in degrees from trv's ms by the head's speed at each
 * level (pdps= / tdps=, ten values each). When the way back is not known
 * (lensd just started, a raw frame, a recall that did not finish, or another
 * preset), or the keys are missing, the hold is ms= as before. */
struct recall_model {
	long base, margin;	/* ms */
	long min;		/* ms: any recall that may move the head holds at least this */
	double rpan, rtilt;	/* deg/s */
	double pdps[10], tdps[10];
	int np, nt;
	struct zt z;		/* ups= */
	int has_ups;
};

static int dps_list(double *v, const char *s)
{
	int n = 0;
	char *e;

	while (n < 10 && *s) {
		v[n] = strtod(s, &e);
		if (e == s || v[n] <= 0)
			return 0;
		n++;
		s = *e == ',' ? e + 1 : e;
	}
	return n;
}

static void recall_key(struct recall_model *m, const char *a)
{
	if (!strncmp(a, "rbase=", 6))
		m->base = atol(a + 6);
	else if (!strncmp(a, "rmargin=", 8))
		m->margin = atol(a + 8);
	else if (!strncmp(a, "rmin=", 5))
		m->min = atol(a + 5);
	else if (!strncmp(a, "rpan=", 5))
		m->rpan = strtod(a + 5, NULL);
	else if (!strncmp(a, "rtilt=", 6))
		m->rtilt = strtod(a + 6, NULL);
	else if (!strncmp(a, "pdps=", 5))
		m->np = dps_list(m->pdps, a + 5);
	else if (!strncmp(a, "tdps=", 5))
		m->nt = dps_list(m->tdps, a + 5);
	else if (!strncmp(a, "ups=", 4)) {
		zt_table(&m->z, a + 4);
		m->has_ups = 1;
	}
}

static long recall_hold(const struct recall_model *m, int n, long max, char *why, size_t wn)
{
	double pan = 0, tilt = 0, tp, tt, tz = 0, t;
	long hold;
	int i;

	if (m->np != 10 || m->nt != 10 || m->rpan <= 0 || m->rtilt <= 0 || !m->has_ups) {
		snprintf(why, wn, "no recall model");
		return max;
	}
	if (!trv.known || trv.ref != n) {
		snprintf(why, wn, !trv.known ? "the way back is not known" : "the head left from preset %d", trv.ref);
		return max;
	}
	seg_close();	/* a frame still turning the head counts to now */
	for (i = 0; i < 10; i++) {
		pan += trv.pan[i] * m->pdps[i] / 1000.0;
		tilt += trv.tilt[i] * m->tdps[i] / 1000.0;
	}
	if (pan < 0)
		pan = -pan;
	if (tilt < 0)
		tilt = -tilt;
	tp = pan / m->rpan * 1000;
	tt = tilt / m->rtilt * 1000;
	if (!trv.zoomed) {
		tz = 0;	/* still the preset's zoom */
	} else if (zoom_fresh && zoom_pos >= 0 && trv.ref_zoom >= 0) {
		if ((zoom_pos > trv.ref_zoom ? zoom_pos - trv.ref_zoom : trv.ref_zoom - zoom_pos) > ZT_TOL)
			tz = zt_time(&m->z, zoom_pos, trv.ref_zoom);
	} else {
		tz = zt_time(&m->z, 0, ZOOM_MAX);	/* the zoom is not known: its longest way */
	}
	t = tp > tt ? tp : tt;
	if (tz > t)
		t = tz;
	hold = m->base + (long)t + m->margin;
	/* out and back adds up to nothing, but the head is a little off and the
	 * board still starts and stops (JL12D2: ~0.9 s for that) */
	if (hold < m->min)
		hold = m->min;
	if (hold > max)
		hold = max;
	snprintf(why, wn, "pan %.1f deg %.0f ms, tilt %.1f deg %.0f ms, zoom %ld to %ld %.0f ms", pan, tp, tilt, tt,
		 zoom_fresh ? zoom_pos : -1L, trv.ref_zoom, tz);
	return hold;
}

/* ---- the head file (-H) ------------------------------------------------- */

static int is_num(const char *s, int neg, int frac)
{
	int digits = 0, dot = 0;

	if (neg && *s == '-')
		s++;
	for (; *s; s++) {
		if (*s >= '0' && *s <= '9')
			digits++;
		else if (*s == '.' && frac && !dot++ && digits)
			;
		else
			return 0;
	}
	return digits > 0 && s[-1] != '.';
}

/* n numbers in v (blank-separated); all > 0 when pos */
static int num_list(const char *v, int n, int pos, double *d, long *l)
{
	char buf[256], *tok, *save;
	int i = 0;

	snprintf(buf, sizeof(buf), "%s", v);
	for (tok = strtok_r(buf, " ", &save); tok; tok = strtok_r(NULL, " ", &save)) {
		if (i >= n || !is_num(tok, !pos, pos))
			return 0;
		if (pos && strtod(tok, NULL) <= 0)
			return 0;
		if (d)
			d[i] = strtod(tok, NULL);
		if (l)
			l[i] = atol(tok);
		i++;
	}
	return i == n;
}

/* "a b c" as "a,b,c" */
static void commas(char *out, size_t n, const char *v)
{
	size_t i = 0;

	while (*v == ' ')
		v++;
	for (; *v && i + 1 < n; v++)
		if (*v != ' ' || (v[1] && v[1] != ' '))
			out[i++] = *v == ' ' ? ',' : *v;
	out[i] = 0;
}

static int only(const char *s, const char *set)
{
	return s[strspn(s, set)] == 0;
}

static void kv_add(char *out, size_t n, const char *k, const char *v)
{
	size_t l = strlen(out);

	if (*v && is_num(v, 0, 0))
		snprintf(out + l, n - l, " %s=%s", k, v);
}

/* the values of heads/<head>.conf; 0 when the file cannot be read */
static int head_load(const char *path)
{
	static const char *const keys[] = {
		"HEAD_FOV", "HEAD_PAN_DPS", "HEAD_TILT_DPS", "HEAD_PAN_DEAD_MS", "HEAD_PAN_RAMP_MS",
		"HEAD_TILT_DEAD_MS", "HEAD_TILT_RAMP_MS", "HEAD_SETTLE_MS", "HEAD_PRESET_MS", "HEAD_RECALL",
		"HEAD_ZOOM_FOV", "HEAD_ZOOM_UPS", "HEAD_ZOOM_DEAD_MS", "HEAD_ZOOM_TICK_MS", "HEAD_ZOOM_TOL",
		"HEAD_ZOOM_MAX_MS", "HEAD_ZOOM_STEP", "HEAD_QUERY", "HEAD_AXIS_REST_MS",
	};
	enum { FOV, PDPS, TDPS, PDEAD, PRAMP, TDEAD, TRAMP, SETTLE, PRESET, RECALL, ZFOV, ZUPS, ZDEAD, ZTICK,
	       ZTOL, ZMAX, ZSTEP, QUERY, AREST, NKEYS };
	char val[NKEYS][256], line[512], ups[256], w[5][32];
	double fov[2];
	unsigned int i;
	FILE *f = fopen(path, "r");

	memset(&head, 0, sizeof(head));
	memset(val, 0, sizeof(val));
	if (!f)
		return 0;
	while (fgets(line, sizeof(line), f)) {
		char *k = line, *v, *e;

		k += strspn(k, " \t");
		if (*k == '#' || !(v = strchr(k, '=')))
			continue;
		*v++ = 0;
		v[strcspn(v, "\r\n")] = 0;
		if (*v == '"' && (e = strrchr(v + 1, '"'))) {
			*e = 0;
			v++;
		}
		for (i = 0; i < NKEYS; i++)
			if (!strcmp(k, keys[i]))
				snprintf(val[i], sizeof(val[i]), "%s", v);
	}
	fclose(f);
	head.loaded = 1;
	no_query = !strcmp(val[QUERY], "0");

	/* the pan/tilt model, as lensctl's check had it: dead and ramp lists
	 * are ten whole numbers when given, all 0 when not */
	head.pt = num_list(val[FOV], 2, 1, fov, NULL) && num_list(val[PDPS], 10, 1, head.pdps, NULL) &&
		  num_list(val[TDPS], 10, 1, head.tdps, NULL) &&
		  (!*val[PDEAD] || num_list(val[PDEAD], 10, 0, NULL, head.pdead)) &&
		  (!*val[PRAMP] || num_list(val[PRAMP], 10, 0, NULL, head.pramp)) &&
		  (!*val[TDEAD] || num_list(val[TDEAD], 10, 0, NULL, head.tdead)) &&
		  (!*val[TRAMP] || num_list(val[TRAMP], 10, 0, NULL, head.tramp));
	for (i = 0; i < 10; i++)	/* ramps are never negative */
		if (head.pramp[i] < 0 || head.tramp[i] < 0)
			head.pt = 0;
	if (head.pt) {
		char *sp = strchr(val[FOV] + strspn(val[FOV], " "), ' ');

		head.fov = fov[0];
		snprintf(head.vfov, sizeof(head.vfov), "%s", sp ? sp + strspn(sp, " ") : "");
	}
	head.settle = is_num(val[SETTLE], 0, 0) ? atol(val[SETTLE]) : 0;
	head.preset_ms = is_num(val[PRESET], 0, 0) ? atol(val[PRESET]) : 0;
	axis_rest = is_num(val[AREST], 0, 0) ? clampl(atol(val[AREST]), 0, MAX_SETTLE_MS) : 0;
	if (strpbrk(val[ZFOV], "123456789") && only(val[ZFOV], "0123456789:. "))
		snprintf(head.zfov, sizeof(head.zfov), "%s", val[ZFOV]);

	/* zoom_to's keys */
	commas(ups, sizeof(ups), val[ZUPS]);
	if (strpbrk(ups, "123456789") && only(ups, "0123456789:,")) {
		snprintf(head.zkeys, sizeof(head.zkeys), "ups=%s", ups);
		kv_add(head.zkeys, sizeof(head.zkeys), "dead", val[ZDEAD]);
		kv_add(head.zkeys, sizeof(head.zkeys), "tick", val[ZTICK]);
		kv_add(head.zkeys, sizeof(head.zkeys), "tol", val[ZTOL]);
		kv_add(head.zkeys, sizeof(head.zkeys), "max", val[ZMAX]);
		kv_add(head.zkeys, sizeof(head.zkeys), "settle", val[SETTLE]);
		if (head.zfov[0] && is_num(val[ZSTEP], 0, 1)) {
			char zf[256];
			size_t l = strlen(head.zkeys);

			commas(zf, sizeof(zf), head.zfov);
			snprintf(head.zkeys + l, sizeof(head.zkeys) - l, " fov=%s zstep=%s", zf, val[ZSTEP]);
		}

		/* the recall model: base pan_dps tilt_dps margin [min], with the
		 * speed lists and the zoom's speed */
		i = (unsigned int)sscanf(val[RECALL], "%31s %31s %31s %31s %31s", w[0], w[1], w[2], w[3], w[4]);
		if (head.pt && (i == 4 || i == 5) && is_num(w[0], 0, 0) && is_num(w[1], 0, 1) &&
		    is_num(w[2], 0, 1) && is_num(w[3], 0, 0) && (i == 4 || is_num(w[4], 0, 0))) {
			char pd[256], td[256];

			commas(pd, sizeof(pd), val[PDPS]);
			commas(td, sizeof(td), val[TDPS]);
			int len = snprintf(head.rkeys, sizeof(head.rkeys),
					   " rbase=%s rpan=%s rtilt=%s rmargin=%s pdps=%s tdps=%s ups=%s%s%s", w[0],
					   w[1], w[2], w[3], pd, td, ups, i == 5 ? " rmin=" : "", i == 5 ? w[4] : "");

			if (len < 0 || (size_t)len >= sizeof(head.rkeys)) {
				logm(LOG_WARNING, "%s: HEAD_RECALL with its lists too long, not used", path);
				head.rkeys[0] = 0;
			}
		}
	}
	return 1;
}

/* busybox awk had no sqrt, nor does lensd link libm: Newton steps */
static double root(double x)
{
	double r = x > 1 ? x : 1;
	int i;

	if (x <= 0)
		return 0;
	for (i = 0; i < 60; i++)
		r = (r + x / r) / 2;
	return r;
}

/* d degrees at top speed v, dead time L, ramp R: L + R/2 + d/v, or
 * L + sqrt(2dR/v) when the move ends inside the ramp; never under 40 ms */
static long leg_ms(double deg, double v, long L, long R)
{
	double d = deg < 0 ? -deg : deg, m;

	if (d < 0.005)
		return 0;
	if (R > 0 && d < v * R / 2000)
		m = L + 1000 * root(2 * d * R / 1000 / v);
	else
		m = L + R / 2.0 + 1000 * d / v;
	return m < 40 ? 40 : (long)(m + 0.5);
}

/* the horizontal FOV at this zoom over the wide end's: a RelativeMove's
 * degrees are of the view as it is */
static double fov_scale(long zoom)
{
	char buf[sizeof(head.zfov)], *tok, *save;
	double z0 = 0, h0 = 0, z1, h1;
	int n = 0;

	if (!head.zfov[0] || zoom < 0)
		return 1;
	snprintf(buf, sizeof(buf), "%s", head.zfov);
	for (tok = strtok_r(buf, " ", &save); tok; tok = strtok_r(NULL, " ", &save), n++) {
		if (sscanf(tok, "%lf:%lf", &z1, &h1) != 2)
			return 1;
		if (!n && zoom <= z1)
			return h1 / head.fov;
		if (n && zoom <= z1)
			return (h0 + (h1 - h0) * (zoom - z0) / (z1 - z0)) / head.fov;
		z0 = z1;
		h0 = h1;
	}
	return n ? h0 / head.fov : 1;
}

/* an ONVIF speed 0-1 as a level 1-10: stock's floor(10|v|) + 1 */
static int speed_level(double v)
{
	if (v < 0)
		v = -v;
	return clampi((int)(v * 10 + 1e-9) + 1, 1, 10);
}

/* pan <v> | tilt <v> | pantilt <vx> <vy>: an ONVIF ContinuousMove, the sign
 * for the direction and the size for the speed; zero is a stop */
static void velocity_move(int fd, double x, double y)
{
	static const char *const dirs[3][3] = {
		{"down_left", "left", "up_left"},
		{"down", NULL, "up"},
		{"down_right", "right", "up_right"},
	};
	int sx = (x > 0) - (x < 0), sy = (y > 0) - (y < 0), lx = speed_level(x), ly = speed_level(y);
	char line[32];

	if (!sx && !sy) {
		snprintf(line, sizeof(line), "stop");
	} else {
		int l = !sx ? ly : !sy ? lx : lx > ly ? lx : ly;

		snprintf(line, sizeof(line), "%s %d", dirs[sx + 1][sy + 1], l);
	}
	command(fd, line);
}

/* move_rel <pan_deg> <tilt_deg> [zoom] [speed 0-1] [id=X]: an ONVIF
 * RelativeMove, turned into a rel (leg times from the head's speeds, scaled
 * by the FOV at this zoom) and its zoom term into a zoom_to after the legs.
 * The command it becomes, in line; 0 when there is nothing to send. */
static int rel_line(char *line, size_t n, const double v[4], const char *id, long zoom)
{
	char zr[16] = "";
	double k, s = v[3] < 0 ? -v[3] : v[3];
	long pm, tm, r;
	int l;

	if (v[2] != 0 && !head.zkeys[0])
		logm(LOG_INFO, "move_rel: no zoom calibration, the zoom term is ignored");
	else if (v[2] != 0) {
		r = clampl(v[2] < 0 ? -(long)(-v[2] + 0.5) : (long)(v[2] + 0.5), -ZOOM_MAX, ZOOM_MAX);
		if (r)
			snprintf(zr, sizeof(zr), "%+ld", r);
	}
	l = clampi((int)(10 * (s > 1 ? 1 : s)) + 1, 1, 10);
	k = fov_scale(zoom);
	pm = leg_ms(v[0] * k, head.pdps[l - 1], head.pdead[l - 1], head.pramp[l - 1]);
	tm = leg_ms(v[1] * k, head.tdps[l - 1], head.tdead[l - 1], head.tramp[l - 1]);
	if (!pm && !tm) {
		if (zr[0])
			return snprintf(line, n, "zoom_to %s %s%s", zr, head.zkeys, id) < (int)n;
		return id[0] && snprintf(line, n, "noop%s", id) < (int)n;
	}
	return snprintf(line, n, "rel %ld %ld %d %d settle=%ld%s%s%s%s%s", v[0] < 0 ? -pm : pm, v[1] < 0 ? -tm : tm,
			l, l, head.settle, id, zr[0] ? " zoom=" : "", zr, zr[0] ? " " : "",
			zr[0] ? head.zkeys : "") < (int)n;
}

static void move_rel(int fd)
{
	double v[4] = {0, 0, 0, 1};
	char *arg, id[48] = "", line[sizeof(motion.then) + 64];
	int n = 0;

	while ((arg = strtok(NULL, " \t\r\n"))) {
		if (!strncmp(arg, "id=", 3))
			snprintf(id, sizeof(id), " id=%.40s", arg + 3);
		else if (n < 4)
			v[n++] = strtod(arg, NULL);
	}
	if (!head.pt) {
		logm(LOG_WARNING, "move_rel: no head calibration (-H), no relative moves");
		if (id[0])
			set_move_id(id + 4);
		status_write();
		return;
	}
	if (rel_line(line, sizeof(line), v, id, zoom_pos))
		command(fd, line);
}

/* A zoom_to or preset_goto from a caller that sent the head's keys itself
 * (an older lensctl, a test) goes as it came; one without gets them here. */
static const char *with_head_keys(const char *line, char *buf, size_t n)
{
	if (!strncmp(line, "zoom_to ", 8) && head.zkeys[0] && !strstr(line, "ups=")) {
		snprintf(buf, n, "%.*s %s", (int)strcspn(line, "\r\n"), line, head.zkeys);
		return buf;
	}
	if (!strncmp(line, "preset_goto ", 12) && head.preset_ms > 0 && !strstr(line, "ms=")) {
		snprintf(buf, n, "%.*s ms=%ld%s", (int)strcspn(line, "\r\n"), line, head.preset_ms, head.rkeys);
		return buf;
	}
	return line;
}

static void command(int fd, char *line)
{
	static const struct {
		const char *name;
		unsigned char c1, c2, d1, d2;
		int axes; /* bit 0: pan speed in d1, bit 1: tilt speed in d2 */
	} verbs[] = {
		{"zoom_in", 0x00, 0x20, 0x01, 0x01, 0},   {"zoom_out", 0x00, 0x40, 0x01, 0x01, 0},
		{"focus_far", 0x00, 0x80, 0x00, 0x00, 0}, {"focus_near", 0x01, 0x00, 0x00, 0x00, 0},
		{"left", 0x00, 0x04, 0x00, 0x00, 1},      {"right", 0x00, 0x02, 0x00, 0x00, 1},
		{"up", 0x00, 0x08, 0x00, 0x00, 2},        {"down", 0x00, 0x10, 0x00, 0x00, 2},
		{"up_left", 0x00, 0x0c, 0x00, 0x00, 3},   {"up_right", 0x00, 0x0a, 0x00, 0x00, 3},
		{"down_left", 0x00, 0x14, 0x00, 0x00, 3}, {"down_right", 0x00, 0x12, 0x00, 0x00, 3},
	};
	/* Pelco-D set / call / clear; the board stores the positions itself */
	static const struct {
		const char *name;
		unsigned char c2;
	} presets[] = {
		{"preset_set", 0x03}, {"preset_goto", 0x07}, {"preset_clear", 0x05},
	};
	char keyed[1024], *cmd;
	unsigned int i;

	if (line != (cmd = (char *)with_head_keys(line, keyed, sizeof(keyed))))
		line = cmd;
	cmd = strtok(line, " \t\r\n");
	if (!cmd)
		return;
	if (!strcmp(cmd, "pan") || !strcmp(cmd, "tilt") || !strcmp(cmd, "pantilt")) {
		char *a = strtok(NULL, " \t\r\n"), *b = strtok(NULL, " \t\r\n");
		double x = a ? strtod(a, NULL) : 0, y = b ? strtod(b, NULL) : 0;

		if (!strcmp(cmd, "tilt"))
			velocity_move(fd, 0, x);
		else
			velocity_move(fd, x, cmd[3] ? y : 0);
	} else if (!strcmp(cmd, "reverse")) {
		char *a = strtok(NULL, " \t\r\n"), *b = strtok(NULL, " \t\r\n");

		if (a)
			rev_pan = atoi(a) != 0;
		if (b)
			rev_tilt = atoi(b) != 0;
		logm(LOG_INFO, "reverse: pan %d, tilt %d", rev_pan, rev_tilt);
		status_write();
	} else if (!strcmp(cmd, "move_rel")) {
		move_rel(fd);
	} else if (!strcmp(cmd, "noop")) {
		/* only its id: the caller sees it taken */
		char *arg;

		while ((arg = strtok(NULL, " \t\r\n")))
			if (!strncmp(arg, "id=", 3))
				set_move_id(arg + 3);
		status_write();
	} else if (!strcmp(cmd, "stop")) {
		/* Nothing of ours moving (a second stop from the page, an ONVIF
		 * Stop after a move ended): one frame for the board, no pause. */
		if (motion.verb)
			move_stop(fd);
		else
			pelco(fd, 0x00, 0x00, 0x00, 0x00);
	} else if (!strcmp(cmd, "rel")) {
		rel_move(fd);
	} else if (!strcmp(cmd, "zoom_to")) {
		zoom_to(fd);
	} else if (!strcmp(cmd, "query")) {
		send_query(fd);
	} else if (!strcmp(cmd, "raw")) {
		unsigned char b[32];
		size_t n = 0;
		char *tok;

		while (n < sizeof(b) && (tok = strtok(NULL, " \t\r\n")))
			b[n++] = (unsigned char)strtoul(tok, NULL, 16);
		at_preset = 0;	/* a raw frame may move the head */
		trv.known = 0;
		tx_log(b, n);
		put(fd, b, n);
	} else if (af_command(cmd)) {
		/* the autofocus feed's own */
	} else {
		for (i = 0; i < sizeof(presets) / sizeof(*presets); i++)
			if (!strcmp(cmd, presets[i].name)) {
				char *arg = strtok(NULL, " \t\r\n");
				int n = arg ? atoi(arg) : 0;
				long ms = 0;
				struct recall_model rm = {0};

				if (n < 1 || n > 255) {
					logm(LOG_WARNING, "%s: preset 1-255 expected", cmd);
					return;
				}
				while ((arg = strtok(NULL, " \t\r\n")))
					if (!strncmp(arg, "ms=", 3))
						ms = atol(arg + 3);
					else if (!strncmp(arg, "id=", 3))
						set_move_id(arg + 3);
					else
						recall_key(&rm, arg);
				/* A recall of the preset the head is at (its last recall
				 * finished, and no frame since could have moved it): the
				 * board has nowhere to go, so it is over at once. The frame
				 * still goes out: the board may have missed the last one,
				 * and nothing reads the pan and tilt back. Frigate
				 * sends one when a track it never moved for times out:
				 * 7.5 s of MOVING for no travel on a JL12D2, 2026-11-08
				 * 14:24:50, and a new object then would have been dropped. */
				if (presets[i].c2 == 0x07 && ms > 0 && n == at_preset && !motion.verb) {
					logm(LOG_INFO, "preset_goto %d: the head should be there already (its last recall, nothing since): no hold",
					     n);
					pelco(fd, 0x00, 0x07, 0x00, (unsigned char)n);
					at_preset = n;
					/* if it did move the head, the zoom read is wrong */
					query_at[0] = now_ms() + 7600;
					status_write();	/* the caller sees its id, not moving */
					logm(LOG_DEBUG, "command %s", cmd);
					return;
				}
				/* a recall replaces a zoom_to (the recall sets the zoom) */
				if (presets[i].c2 == 0x07 && motion.verb == zoom_to_verb) {
					zt_cancel(fd);
					memset(&motion, 0, sizeof(motion));
				}
				if (presets[i].c2 == 0x07)
					motion.again = 0;	/* the last recall's */
				pelco(fd, 0x00, presets[i].c2, 0x00, (unsigned char)n);
				/* A recall moves the head with no moving flag from the
				 * board; ms= (the head's longest recall) stands in for it,
				 * or less when lensd knows the way back (recall_hold). */
				if (presets[i].c2 == 0x07 && ms > 0) {
					char why[160];

					ms = recall_hold(&rm, n, ms > MAX_MOVE_MS ? MAX_MOVE_MS : ms, why, sizeof(why));
					logm(LOG_INFO, "preset_goto %d: hold %ld ms (%s)", n, ms, why);
					trv.known = 0;	/* until this recall has finished */
					memset(&motion, 0, sizeof(motion));
					motion.verb = "preset";
					motion.t0 = now_ms();
					motion.hold = 1;
					motion.preset = n;
					motion.again = motion.t0 + RECALL_AGAIN_MS;
					motion.until = now_ms() + ms;
					zoom_moves();	/* a preset has its own zoom */
					settle_until = 0;
				} else if (presets[i].c2 == 0x07) {
					trv.known = 0;	/* no end, so no start for the travel */
					/* no hold, so no end: the longest recall measured */
					zoom_fresh = 0;
					zoom_still_at = now_ms() + 7500;
					query_at[0] = zoom_still_at + 100;
				}
				status_write();
				break;
			}
		if (i < sizeof(presets) / sizeof(*presets)) {
			logm(LOG_DEBUG, "command %s", cmd);
			return;
		}
		for (i = 0; i < sizeof(verbs) / sizeof(*verbs); i++)
			if (!strcmp(cmd, verbs[i].name)) {
				unsigned char d1 = verbs[i].d1, d2 = verbs[i].d2;
				int lvl = 5;
				long ms = 0;
				char *arg;

				while ((arg = strtok(NULL, " \t\r\n")))
					if (!strncmp(arg, "ms=", 3))
						ms = atol(arg + 3);
					else
						lvl = atoi(arg);
				if (lvl < 1)
					lvl = 1;
				if (lvl > 10)
					lvl = 10;
				if (verbs[i].axes & 1)
					d1 = pt_speed[lvl - 1];
				if (verbs[i].axes & 2)
					d2 = pt_speed[lvl - 1];
				move(fd, verbs[i].name, verbs[i].c1, verbs[i].c2, d1, d2, verbs[i].axes ? lvl : 0, ms);
				break;
			}
		if (i == sizeof(verbs) / sizeof(*verbs)) {
			logm(LOG_WARNING, "unknown command: %s", cmd);
			return;
		}
	}
	logm(LOG_DEBUG, "command %s", cmd);
}

static int fifo_open(const char *path)
{
	mkfifo(path, 0600);
	/* O_RDWR keeps a writer open, so the FIFO never reports EOF between clients */
	return open(path, O_RDWR | O_NONBLOCK);
}

/* What a line asks for: HELD a held move, HALT a stop, 0 anything else */
enum { HALT = 1, HELD };
static int line_kind(const char *line)
{
	char verb[16] = "";
	double x = 0, y = 0;

	sscanf(line, "%15s %lf %lf", verb, &x, &y);
	if (!strcmp(verb, "pan") || !strcmp(verb, "tilt"))
		return x != 0 ? HELD : HALT;
	if (!strcmp(verb, "pantilt"))
		return x != 0 || y != 0 ? HELD : HALT;
	if (!strcmp(verb, "stop"))
		return HALT;
	return held_move(verb) ? HELD : 0;
}

/* A head that needs its rest (axis_wait) keeps commands waiting, and each held
 * move among them would wait again: a drag round the page's joystick left its
 * stop 2 s behind. So a held move that the next command replaces already is not
 * sent. The FIFO is read again before each command, for those that came while
 * the last one waited. */
static void fifo_poll(int ffd, int fd)
{
	static char buf[1024];	/* a rel with the zoom_to keys is ~250 bytes */
	static size_t len;
	ssize_t n;
	char *nl, *end;

	for (;;) {
		int skip = 0;

		n = read(ffd, buf + len, sizeof(buf) - 1 - len);
		if (n > 0)
			len += (size_t)n;
		buf[len] = 0;
		if (!(nl = strchr(buf, '\n'))) {
			if (len == sizeof(buf) - 1)
				len = 0;
			if (n <= 0)
				return;
			continue;
		}
		*nl = 0;
		if (axis_rest && (end = strchr(nl + 1, '\n'))) {
			*end = 0;
			skip = line_kind(buf) == HELD && line_kind(nl + 1);
			*end = '\n';
		}
		if (skip)
			logm(LOG_DEBUG, "%s: replaced already, not sent", buf);
		else
			command(fd, buf);
		memmove(buf, nl + 1, len - (size_t)(nl + 1 - buf) + 1);
		len -= (size_t)(nl + 1 - buf);
	}
}

int main(int argc, char **argv)
{
	const char *port = "/dev/ttyS2", *fifo = "/run/lensd.cmd", *head_path = NULL;
	char opts[32];
	long period;
	ms_t last_check = 0;
	int hz = 25, fd, ffd, opt, check = 0;

	snprintf(opts, sizeof(opts), "p:f:s:r:H:cXYvP%s", af_opts);
	while ((opt = getopt(argc, argv, opts)) != -1) {
		switch (opt) {
		case 'p': port = optarg; break;
		case 'f': fifo = optarg; break;
		case 's': status_path = optarg; break;
		case 'r': hz = atoi(optarg); break;
		case 'v': verbose = 1; break;
		case 'P': pelco_only = 1; break;
		case 'H': head_path = optarg; break;
		case 'c': check = 1; break;
		case 'X': rev_pan = 1; break;
		case 'Y': rev_tilt = 1; break;
		default:
			if (af_option(opt, optarg))
				break;
			fprintf(stderr, "usage: lensd [-p port] [-f fifo] [-s status] [-r hz] [-H head.conf] [-c] [-X] [-Y] [-v] [-P]%s\n",
				af_usage);
			return 2;
		}
	}
	if (head_path && !head_load(head_path) && !check)
		fprintf(stderr, "lensd: %s: %s\n", head_path, strerror(errno));
	/* -c: what the head file allows, for S33lensd's ONVIF set-up */
	if (check) {
		if (head.pt)
			printf("fov=%g %s\n", head.fov, head.vfov);
		if (head.zkeys[0])
			printf("zoom=%s\n", head.zkeys);
		return head.pt || head.zkeys[0] ? 0 : 2;
	}
	openlog("lensd", LOG_PID, LOG_DAEMON);
	if (hz < 1 || hz > 60)
		hz = 25;
	period = 1000 / hz;
	feed_hz = pelco_only ? 0 : hz;

	if ((fd = port_open(port)) < 0) {
		logm(LOG_ERR, "%s: %s", port, strerror(errno));
		return 1;
	}
	if (!pelco_only && af_start(fd))
		return 1;
	status_write();
	send_query(fd);
	ffd = fifo_open(fifo);

	for (feed_next = now_ms();;) {
		if (!pelco_only)
			af_frame(fd, hz);
		rx_drain(fd);
		if (ffd >= 0 && now_ms() >= fifo_after)	/* a stop's frames and settle first (stop_soon) */
			fifo_poll(ffd, fd);
		motion_tick(fd);
		if (!pelco_only && now_ms() - last_check > 5000) {
			last_check = now_ms();
			af_check();
		}
		feed_next += period;
		while (now_ms() < feed_next) {
			if (motion.verb == zoom_to_verb)
				rx_drain(fd);	/* zoom_to waits on a reply */
			motion_tick(fd);
			usleep(2000);
		}
		if (now_ms() - feed_next > 1000)
			feed_next = now_ms();
	}
	return 0;
}
