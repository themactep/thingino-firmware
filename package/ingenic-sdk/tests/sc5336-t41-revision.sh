#!/bin/sh
# Host test for the ingenic-sdk patch "sensor-t41-sc5336-deterministic-revision-
# timing-set" (T41 sc5336 chip-revision timing set). Applies the patch to every
# sc5336.c copy it touches in the pinned upstream SDK, extracts the revision /
# timing-set / s_stream code and runs it against a scripted i2c bus with a fake
# clock.
#
# The SDK ships this driver once per kernel tree, so the patch carries one hunk
# set per copy. All copies must end up with the same code block; the harness
# then runs on the first one.
#
# Run: sh package/ingenic-sdk/tests/sc5336-t41-revision.sh [sdk-root]
# Without an argument the pinned files (INGENIC_SDK_SITE/INGENIC_SDK_VERSION)
# are downloaded. Exit 0 = PASS.

HERE=$(cd "$(dirname "$0")" && pwd)
PKG=$(dirname "$HERE")
PATCH=
for p in "$PKG"/[0-9]*-sensor-t41-sc5336-deterministic-revision-timing-set.patch; do
	[ -f "$p" ] && PATCH=$p && break
done
[ -f "$PATCH" ] || {
	echo "FAIL: patch not found in $PKG"
	exit 1
}
# every sensor source the patch touches, in patch order
RELS=$(sed -n 's|^--- a/\([^[:space:]]*sc5336\.c\).*|\1|p' "$PATCH")
[ -n "$RELS" ] || {
	echo "FAIL: no sc5336.c path in $PATCH"
	exit 1
}
CC=${HOSTCC:-cc}
D=$(mktemp -d -p "${TMPDIR:-/tmp}")
trap 'rm -rf "$D"' EXIT

VER=$(sed -n 's/^INGENIC_SDK_VERSION *= *//p' "$PKG/ingenic-sdk.mk")
REPO=$(sed -n 's|^INGENIC_SDK_SITE *= *https://github.com/||p' "$PKG/ingenic-sdk.mk")
for rel in $RELS; do
	mkdir -p "$D/src/$(dirname "$rel")"
	if [ -n "$1" ]; then
		cp "$1/$rel" "$D/src/$rel" || exit 2
	else
		URL=https://raw.githubusercontent.com/$REPO/$VER/$rel
		curl -fsSL -o "$D/src/$rel" "$URL" || {
			echo "download failed: $URL"
			exit 2
		}
	fi
done
(cd "$D/src" && patch -s -p1 <"$PATCH") || {
	echo "FAIL: patch does not apply"
	exit 1
}

# One block per patched copy; they must be identical, the harness runs on the
# first (the kernel tree T41 profiles build).
n=0
for rel in $RELS; do
	n=$((n + 1))
	sed -n '/^static int rev_poll_ms/,/^static int sensor_set_fps/p' "$D/src/$rel" | sed '$d' >"$D/fn.$n.c"
	[ -s "$D/fn.$n.c" ] || {
		echo "FAIL: code block not found in $rel"
		exit 1
	}
done
i=2
while [ "$i" -le "$n" ]; do
	if ! cmp -s "$D/fn.1.c" "$D/fn.$i.c"; then
		echo "FAIL: the copies the patch touches disagree, its hunk sets drifted apart:"
		diff "$D/fn.1.c" "$D/fn.$i.c" | head -n 20
		exit 1
	fi
	i=$((i + 1))
done
[ "$n" -gt 1 ] && echo "$n patched copies carry the same block"
mv "$D/fn.1.c" "$D/fn.c"

cat >"$D/t.c" <<'C'
#include <stdio.h>
#include <stdarg.h>
#include <stddef.h>
#include <string.h>
#include <errno.h>
typedef unsigned short uint16_t;
#define module_param(a, b, c)
#define MODULE_PARM_DESC(a, b)
#define S_IRUGO 0
#define KERN_ERR "<3>"
#define KERN_WARNING "<4>"
#define KERN_INFO "<6>"
#define SENSOR_NAME "sc5336"
#define ARRAY_SIZE(a) ((int)(sizeof(a) / sizeof((a)[0])))
#define container_of(p, t, m) ((t *)((char *)(p) - offsetof(t, m)))
#define ISP_INFO(...) do { } while (0)
#define ISP_WARNING(...) do { } while (0)
enum { TX_ISP_MODULE_INIT = 1, TX_ISP_MODULE_RUNNING = 2 };
struct tx_isp_subdev { int x; };
struct tx_isp_sensor { struct tx_isp_subdev sd; struct { int state; } video; };
struct tx_isp_initarg { int enable; };
struct regval_list { int x; };
static struct regval_list init_regs[1], sensor_stream_on_mipi[1], sensor_stream_off_mipi[1];
static struct { struct regval_list *regs; } win = { init_regs }, *wsize = &win;
#define sd_to_sensor_device(sd) container_of(sd, struct tx_isp_sensor, sd)

/* fake clock: HZ=100, i2c transfer 100 us */
static unsigned long now_us;
#define jiffies (now_us / 10000UL)
#define msecs_to_jiffies(ms) (((unsigned long)(ms) + 9) / 10)
#define time_before(a, b) ((long)((a) - (b)) < 0)
static void usleep_range(int a, int b) { (void)b; now_us += a; }

/* scripted bus */
static int seq_val[64], seq_ret[64], n_seq, rev_reads;
static unsigned char regs[0x10000];
static int drop_writes, write_err, rb_mismatch, writes, set_writes, arr_err;
static int n_init, n_on, n_off;
static char logbuf[4096];
static int n_err, n_warn, n_info;
static int printk(const char *fmt, ...) {
	va_list ap; char line[256];
	va_start(ap, fmt); vsnprintf(line, sizeof(line), fmt, ap); va_end(ap);
	if (!strncmp(line, "<3>", 3)) n_err++;
	else if (!strncmp(line, "<4>", 3)) n_warn++;
	else n_info++;
	strncat(logbuf, line, sizeof(logbuf) - strlen(logbuf) - 1);
	return 0;
}
static int sensor_read(struct tx_isp_subdev *sd, uint16_t r, unsigned char *v) {
	(void)sd; now_us += 100;
	if (r == 0x3040) {
		int i = rev_reads < n_seq ? rev_reads : n_seq - 1;
		rev_reads++;
		if (seq_ret[i]) return seq_ret[i];
		*v = seq_val[i]; return 0;
	}
	*v = rb_mismatch ? (unsigned char)(regs[r] ^ 0x01) : regs[r];
	return 0;
}
static int sensor_write(struct tx_isp_subdev *sd, uint16_t r, unsigned char v) {
	(void)sd; now_us += 100; writes++;
	if (r == 0x3258 || r == 0x3249 || r == 0x3934 || r == 0x3935 || r == 0x3937) set_writes++;
	if (write_err) return -EIO;
	if (drop_writes > 0) { drop_writes--; return 0; }
	regs[r] = v; return 0;
}
static int sensor_write_array(struct tx_isp_subdev *sd, struct regval_list *vals) {
	(void)sd;
	if (vals == init_regs) { n_init++; return arr_err; }
	if (vals == sensor_stream_on_mipi) n_on++;
	if (vals == sensor_stream_off_mipi) n_off++;
	return 0;
}

#include "fn.c"

static int fails;
static void check(const char *n, long got, long want) {
	if (got != want) { printf("FAIL %s: %ld != %ld\n", n, got, want); fails++; }
}
static void checkr(const char *n, long got, long lo, long hi) {
	if (got < lo || got > hi) { printf("FAIL %s: %ld not in %ld..%ld\n", n, got, lo, hi); fails++; }
}
static void bus(int n, const int *v, const int *r) {
	int i;
	n_seq = n;
	for (i = 0; i < n; i++) { seq_val[i] = v[i]; seq_ret[i] = r ? r[i] : 0; }
	rev_reads = 0; now_us = 123456; logbuf[0] = 0; n_err = n_warn = n_info = 0;
	drop_writes = write_err = rb_mismatch = writes = set_writes = arr_err = 0;
	n_init = n_on = n_off = 0;
}
static struct sc5336_state st, st2;
static struct tx_isp_subdev *sd = &st.sensor.sd;
static void fresh(struct sc5336_state *s) { memset(s, 0, sizeof(*s)); s->revision = -1; s->sensor.video.state = TX_ISP_MODULE_INIT; }
#define EL (long)(now_us - 123456)
static int set_is(int a, int b, int c, int d, int e) {
	return regs[0x3258] == a && regs[0x3249] == b && regs[0x3934] == c && regs[0x3935] == d && regs[0x3937] == e;
}

int main(void) {
	struct tx_isp_initarg on = { 1 }, off = { 0 };
	int ok = 0;

	/* --- revision poll --- */
	fresh(&st);
	{ int v[] = {3}; bus(1, v, 0); check("rev 0x03 first", sensor_get_revision(sd), 3);
	  check("two equal reads", rev_reads, 2); check("cached 3", st.revision, 3); check("info once", n_info, 1); }
	{ int v[] = {3}; bus(1, v, 0); sensor_get_revision(sd); check("no log when unchanged", n_info + n_warn + n_err, 0); }
	{ int v[] = {0, 0, 0, 3}; bus(4, v, 0); check("late 0x03", sensor_get_revision(sd), 3); check("late reads", rev_reads, 5); }
	{ int v[] = {0, 0xff, 3}; bus(3, v, 0); check("single 0xff not taken", sensor_get_revision(sd), 3); check("0xff reads", rev_reads, 4); }
	{ int v[] = {3, 0, 3}; bus(3, v, 0); check("3,0,3 needs pair", sensor_get_revision(sd), 3); check("3,0,3 reads", rev_reads, 4); }
	{ int v[] = {0}; bus(1, v, 0); check("timeout keeps cached 3", sensor_get_revision(sd), 3);
	  checkr("timeout is real time (us)", EL, 20000, 31000); check("timeout warns", n_warn, 1); }
	{ int v[] = {0}; int r[] = {-121}; bus(1, v, r); check("i2c error keeps cached 3", sensor_get_revision(sd), 3);
	  check("error code logged", strstr(logbuf, "last i2c error -121") != NULL, 1); checkr("i2c error bounded", EL, 20000, 31000); }
	{ int v[] = {0, 3, 3}; int r[] = {-5, -5, 0}; bus(3, v, r); check("error then 3", sensor_get_revision(sd), 3); }

	/* revision 0x00 chip */
	fresh(&st);
	{ int v[] = {0}; bus(1, v, 0); check("stable 0x00 confirmed", sensor_get_revision(sd), 0); check("cached 0", st.revision, 0);
	  checkr("first 0x00 waits the window", EL, 20000, 31000); check("0x00 info once", n_info, 1); check("0x00 no warning", n_warn + n_err, 0); }
	{ int v[] = {0}; bus(1, v, 0); check("cached 0x00 fast", sensor_get_revision(sd), 0); check("cached 0x00 two reads", rev_reads, 2);
	  checkr("cached 0x00 quick", EL, 0, 2000); check("cached 0x00 silent", n_info + n_warn + n_err, 0); }
	{ int v[] = {3}; bus(1, v, 0); check("cached 0x00 then 0x03", sensor_get_revision(sd), 3); check("now 3", st.revision, 3); }

	/* never readable */
	fresh(&st);
	{ int v[] = {0}; int r[] = {-5}; bus(1, v, r); check("unknown -> 0x00 set", sensor_get_revision(sd), 0); check("not cached", st.revision, -1);
	  check("error line", n_err, 1); check("ret logged", strstr(logbuf, "last i2c error -5") != NULL, 1); }
	{ int v[] = {0, 0, 3, 3}; int r[] = {-5, 0, 0, 0}; bus(4, v, r); check("0 then 3 uncached", sensor_get_revision(sd), 3); }

	/* unknown revision value */
	fresh(&st);
	{ int v[] = {0x41}; bus(1, v, 0); check("rev 0x41", sensor_get_revision(sd), 0x41); check("unknown noted", strstr(logbuf, "unknown") != NULL, 1); }

	/* rev_poll_ms bounds */
	fresh(&st);
	rev_poll_ms = 0; { int v[] = {0, 3}; bus(2, v, 0); check("ms=0 one read", sensor_get_revision(sd), 0); check("ms=0 reads", rev_reads, 1); }
	rev_poll_ms = -7; { int v[] = {3}; bus(1, v, 0); check("ms<0 one read", sensor_get_revision(sd), 3); check("ms<0 reads", rev_reads, 1); check("ms<0 no cache", st.revision, -1); }
	rev_poll_ms = 100000; { int v[] = {0}; bus(1, v, 0); sensor_get_revision(sd); checkr("ms clamped to 100", EL, 100000, 111000); }
	rev_poll_ms = 20;

	/* per instance */
	fresh(&st); fresh(&st2);
	{ int v[] = {3}; bus(1, v, 0); sensor_get_revision(sd); }
	check("instance 2 untouched", st2.revision, -1);
	{ int v[] = {0}; bus(1, v, 0); sensor_get_revision(&st2.sensor.sd); check("instance 2 own 0x00", st2.revision, 0); check("instance 1 still 3", st.revision, 3); }

	/* --- checked writes --- */
	bus(1, (int[]){3}, 0); regs[0x3258] = 0x0c; drop_writes = 1;
	check("lost write retried", sensor_write_checked(sd, 0x3258, 0x08), 0); check("retried value", regs[0x3258], 0x08); check("two writes", writes, 2);
	bus(1, (int[]){3}, 0); check("one write", sensor_write_checked(sd, 0x3249, 0x07), 0); check("one write n", writes, 1);
	bus(1, (int[]){3}, 0); rb_mismatch = 1;
	check("mismatch is not an error", sensor_write_checked(sd, 0x3934, 0x05), 0); check("mismatch tries", writes, 2);
	check("mismatch logged", strstr(logbuf, "not taken") != NULL, 1);
	bus(1, (int[]){3}, 0); write_err = 1;
	check("i2c write error returned", sensor_write_checked(sd, 0x3934, 0x05), -EIO); check("write error tries", writes, 2);
	check("write error logged", strstr(logbuf, "i2c error -5") != NULL, 1);

	/* --- s_stream branches --- */
	fresh(&st); memset(regs, 0, sizeof(regs));
	{ int v[] = {0, 3}; bus(2, v, 0); drop_writes = 1;
	  check("on rev3 ret", sensor_s_stream(sd, &on), 0); check("init table", n_init, 1); check("running", st.sensor.video.state, TX_ISP_MODULE_RUNNING);
	  check("rev3 set", set_is(0x08, 0x07, 0x05, 0x07, 0x74), 1); check("stream on", n_on, 1); }
	{ int v[] = {3}; bus(1, v, 0); memset(regs, 0, sizeof(regs));
	  check("restart ret", sensor_s_stream(sd, &on), 0); check("no init table on restart", n_init, 0); check("restart set", set_is(0x08, 0x07, 0x05, 0x07, 0x74), 1); }
	{ int v[] = {0}; bus(1, v, 0); memset(regs, 0, sizeof(regs));
	  check("not ready keeps rev3 set", sensor_s_stream(sd, &on), 0); check("keeps set", set_is(0x08, 0x07, 0x05, 0x07, 0x74), 1); }
	fresh(&st);
	{ int v[] = {0}; bus(1, v, 0); memset(regs, 0, sizeof(regs));
	  check("on rev0 ret", sensor_s_stream(sd, &on), 0); check("rev0 set", set_is(0x0c, 0x0b, 0x0a, 0x00, 0x75), 1); check("rev0 stream on", n_on, 1); }
	fresh(&st);
	{ int v[] = {0x41}; bus(1, v, 0); memset(regs, 0, sizeof(regs));
	  check("unknown rev ret", sensor_s_stream(sd, &on), 0); check("unknown rev no set", set_writes, 0); check("unknown rev stream on", n_on, 1); }
	fresh(&st);
	{ int v[] = {3}; bus(1, v, 0); rb_mismatch = 1;
	  check("mismatch streams", sensor_s_stream(sd, &on), 0); check("mismatch stream on", n_on, 1); check("mismatch all 5 regs", set_writes, 10); }
	fresh(&st);
	{ int v[] = {3}; bus(1, v, 0); write_err = 1;
	  check("write error fails start", sensor_s_stream(sd, &on), -EIO); check("no stream on after error", n_on, 0); check("stops at first reg", set_writes, 2); }
	fresh(&st);
	{ int v[] = {3}; bus(1, v, 0); arr_err = -EIO;
	  check("init table error", sensor_s_stream(sd, &on), -EIO); check("no 0x3040 read", rev_reads, 0); check("still INIT", st.sensor.video.state, TX_ISP_MODULE_INIT); }
	{ int v[] = {3}; bus(1, v, 0);
	  check("off ret", sensor_s_stream(sd, &off), 0); check("stream off", n_off, 1); check("off no 0x3040 read", rev_reads, 0); check("off no set", set_writes, 0); }

	(void)ok;
	printf(fails ? "sc5336-t41-revision: FAILED %d\n" : "sc5336-t41-revision: PASS\n", fails);
	return fails != 0;
}
C

if ! $CC -Wall -Wno-unused-function -o "$D/t" "$D/t.c" 2>"$D/cc.log"; then
	cat "$D/cc.log"
	echo "FAIL: host compile"
	exit 1
fi
"$D/t"
