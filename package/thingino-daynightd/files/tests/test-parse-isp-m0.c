/* Host-compiled test for daynightd's isp-m0 parser — TEST HARNESS ONLY,
 * never installed on a device (not referenced by thingino-daynightd.mk).
 *
 * Includes the real parser source with the ISP proc paths redirected to a
 * fixture symlink, then verifies parsed fields and the day/night decision
 * signal against four real device dumps:
 *
 *   T31 gc2053 — Wyze Cam v3, ISP H20221206a, legacy field set
 *                (archived live capture, same file format daynightd has
 *                parsed since v1)
 *   T41 gc4023 — ISP H20250310a, Ae-fields / EVLog2 field set
 *                (live capture from ing-noorio-t110-8569, PR #2008)
 *   T20 jxf23  — ISP H201709151519, isp_info field set
 *                (capture from ing-wyze-cam2-e1e2, kept in samples/)
 *   T23 gc2083 — O-KAM QC3, ISP H20241028a, legacy field set, night mode
 *                lit by the IR LEDs only (live capture)
 *
 * Both parsers match field keys at the line start, so a longer field name
 * cannot be swallowed by a shorter one ("MAX SENSOR digital gain" vs "SENSOR
 * digital gain"). That class of collision leaves the parsed values intact and
 * shows up only as a per-sample warning, which is why each parser's warning
 * counter is paired with a broken-capture control below.
 *
 * The T23 dump also drives the night -> day decision with the optional color
 * temperature criterion (daynight.ir_color_temp) and its retry pause.
 *
 * It also checks the EVLog2 scale identity that PR review asked to prove:
 * both ISP generations print 65536*log2(integration_lines x total_gain),
 * so equal exposures print equal numbers and the daemon's default
 * thresholds transfer between platforms unchanged.
 *
 * Build+run from this directory:
 *   gcc -std=gnu99 -O0 -g -I stub -o test-parse-isp-m0 test-parse-isp-m0.c -lm
 *   ./test-parse-isp-m0
 */

#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <math.h>
#include <unistd.h>

/* Redirect both parsers at a symlink the test re-points between fixtures. */
#define ISP_M0_PATH "fixtures/current"
#define ISP_INFO_PATH "fixtures/current"
#define HISTORY_FILE "fixtures/history.tmp"

/* The daemon source has its own main(); demote it. */
#define main daemon_main
#include "../daynightd.c"
#undef main

static int failures = 0;

#define CHECK_INT(desc, got, want) do { \
    if ((got) != (want)) { \
        printf("FAIL %s: got %d, want %d\n", desc, (int)(got), (int)(want)); \
        failures++; \
    } else { \
        printf("ok   %s = %d\n", desc, (int)(got)); \
    } \
} while (0)

#define CHECK_STR(desc, got, want) do { \
    if (strcmp((got), (want)) != 0) { \
        printf("FAIL %s: got \"%s\", want \"%s\"\n", desc, got, want); \
        failures++; \
    } else { \
        printf("ok   %s = \"%s\"\n", desc, got); \
    } \
} while (0)

#define CHECK_RANGE(desc, got, lo, hi) do { \
    if ((got) < (lo) || (got) > (hi)) { \
        printf("FAIL %s: got %d, want %d..%d\n", desc, (int)(got), (int)(lo), (int)(hi)); \
        failures++; \
    } else { \
        printf("ok   %s = %d (in %d..%d)\n", desc, (int)(got), (int)(lo), (int)(hi)); \
    } \
} while (0)

static void point_fixture(const char *target) {
    unlink("fixtures/current");
    if (symlink(target, "fixtures/current") != 0) {
        perror("symlink");
        exit(2);
    }
}

typedef int (*parser_fn)(sensor_sample_t *);

/* Run one parser over the current fixture with warnings enabled and count the
 * "failed to parse" warnings it writes to stderr. Returns -1 when the capture
 * could not be parsed at all, so a missing fixture or a broken symlink fails
 * the check instead of passing on a capture that was never read. */
static int parse_warnings(parser_fn parser) {
    sensor_sample_t w;
    char buf[512];
    int count = 0;
    int rc;
    FILE *cap = tmpfile();
    int saved = dup(fileno(stderr));

    if (!cap || saved < 0) {
        perror("capture stderr");
        exit(2);
    }
    fflush(stderr);
    if (dup2(fileno(cap), fileno(stderr)) < 0) {
        perror("capture stderr");
        exit(2);
    }
    g_config.log_level = 2;
    rc = parser(&w);
    g_config.log_level = 0;
    fflush(stderr);
    dup2(saved, fileno(stderr));
    close(saved);

    rewind(cap);
    while (fgets(buf, sizeof(buf), cap))
        if (strstr(buf, "failed to parse"))
            count++;
    fclose(cap);
    return rc == 0 ? count : -1;
}

/* Copy a capture with one value made unparseable, so the warning counter is
 * proven to see a real parse failure rather than merely not crash. Call it with
 * "fixtures/current" right after pointing the fixture, so it always corrupts
 * whatever capture the checks just ran on. */
static void write_broken(const char *src, const char *dst) {
    char buf[512];
    bool replaced = false;
    FILE *in = fopen(src, "r");
    FILE *out = in ? fopen(dst, "w") : NULL;

    if (!out) {
        perror("broken fixture");
        exit(2);
    }
    while (fgets(buf, sizeof(buf), in)) {
        if (!replaced && starts_with(buf, "SENSOR analog gain :")) {
            fputs("SENSOR analog gain : x\n", out);
            replaced = true;
        } else {
            fputs(buf, out);
        }
    }
    fclose(in);
    fclose(out);
    if (!replaced) {
        fprintf(stderr, "broken fixture: field not found\n");
        exit(2);
    }
}

/* A switch to day on the color temperature, back to night `lasted` seconds
 * later. Returns the time of the switch back. */
static time_t ct_day_for(time_t at, int lasted) {
    ct_note_switch(MODE_DAY, true, at);
    ct_note_switch(MODE_NIGHT, false, at + lasted);
    return at + lasted;
}

/* Records n samples and returns how many of them wrote HISTORY_FILE. */
static int history_writes(int n) {
    sensor_sample_t s;
    int writes = 0;
    init_sample(&s);
    for (int i = 0; i < n; i++) {
        unlink(HISTORY_FILE);
        history_record(&s);
        if (access(HISTORY_FILE, F_OK) == 0) writes++;
    }
    unlink(HISTORY_FILE);
    return writes;
}

int main(void) {
    sensor_sample_t s;
    int rc;

    /* ---------- T41 gc4023 sample (PR #2008 hardware) ---------- */
    point_fixture("t41-proc-jz-isp-m0.txt");
    rc = parse_isp(&s);
    CHECK_INT("t41 parse_isp rc", rc, 0);
    CHECK_STR("t41 platform", s.platform, "t41");
    CHECK_STR("t41 isp_mode", s.isp_mode, "day");
    CHECK_INT("t41 ev_log2", s.ev_log2, 659070);
    CHECK_INT("t41 integration_time", s.integration_time, 1065);
    CHECK_INT("t41 max_integration_time", s.max_integration_time, 1492);
    CHECK_INT("t41 analog_gain", s.analog_gain, 1024);      /* 1.0x */
    CHECK_INT("t41 max_analog_gain", s.max_analog_gain, 65536);
    CHECK_INT("t41 digital_gain", s.digital_gain, 0);
    CHECK_INT("t41 isp_digital_gain", s.isp_digital_gain, 1024); /* 1.0x */
    CHECK_INT("t41 max_isp_digital_gain", s.max_isp_digital_gain, 3072);
    CHECK_INT("t41 wb_rgain", s.wb_rgain, 164);
    CHECK_INT("t41 wb_bgain", s.wb_bgain, 155);
    CHECK_INT("t41 wb_color_temp", s.wb_color_temp, 4910);
    CHECK_INT("t41 primary_signal", s.primary_signal, 659070);
    /* Dim indoor scene: EVLog2 659070 sits past the 550000 night threshold
     * on the transferred defaults — expected for this capture, and exactly
     * what the same exposure would produce on T31 (scale identity below). */
    CHECK_RANGE("t41 brightness_pct", compute_brightness_pct(&s), 44, 52);
    /* T41 dumps carry no "MAX SENSOR" lines, so this guards against future
     * field drift rather than against an existing failure. */
    CHECK_INT("t41 parse warnings", parse_warnings(parse_isp), 0);

    /* ---------- T31 gc2053 sample (legacy field set) ---------- */
    point_fixture("t31-proc-jz-isp-m0.txt");
    rc = parse_isp(&s);
    CHECK_INT("t31 parse_isp rc", rc, 0);
    CHECK_STR("t31 platform", s.platform, "t31");
    CHECK_STR("t31 isp_mode", s.isp_mode, "Day");
    CHECK_INT("t31 ev_log2", s.ev_log2, 439854);
    CHECK_INT("t31 integration_time", s.integration_time, 104);
    CHECK_INT("t31 max_integration_time", s.max_integration_time, 1410);
    CHECK_INT("t31 analog_gain", s.analog_gain, 0);
    CHECK_INT("t31 max_analog_gain", s.max_analog_gain, 160);
    CHECK_INT("t31 digital_gain", s.digital_gain, 0);
    CHECK_INT("t31 isp_digital_gain", s.isp_digital_gain, 0);
    CHECK_INT("t31 max_isp_digital_gain", s.max_isp_digital_gain, 80);
    CHECK_INT("t31 wb_rgain", s.wb_rgain, 474);
    CHECK_INT("t31 wb_bgain", s.wb_bgain, 485);
    CHECK_INT("t31 wb_color_temp", s.wb_color_temp, 5283);
    CHECK_INT("t31 primary_signal", s.primary_signal, 439854);
    CHECK_RANGE("t31 brightness_pct", compute_brightness_pct(&s), 62, 70);
    /* This capture carries "MAX SENSOR digital gain" right after the plain
     * line: unanchored key matching logged a warning for it on every sample
     * until it was matched at the line start. */
    CHECK_INT("t31 parse warnings", parse_warnings(parse_isp), 0);

    /* ---------- warning counter control ----------
     * A matched line with an unparseable value must produce exactly one
     * warning, otherwise a green "parse warnings = 0" proves nothing. */
    write_broken("fixtures/current", "fixtures/broken.txt");
    point_fixture("broken.txt");
    CHECK_INT("broken value -> 1 warning", parse_warnings(parse_isp), 1);
    unlink("fixtures/broken.txt");

    /* ---------- T20 isp_info sample (own field set and parser) ----------
     * isp-m0 opens the same redirected path, so the isp_info parser is called
     * directly. Values are the source of truth for T20: that parser has no
     * unmatched-line counter of its own. */
    point_fixture("../../../samples/t20-proc-js-isp-info.txt");
    init_sample(&s);
    rc = parse_isp_info(&s);
    CHECK_INT("t20 parse_isp_info rc", rc, 0);
    CHECK_STR("t20 platform", s.platform, "t20");
    CHECK_STR("t20 isp_mode", s.isp_mode, "Day");
    CHECK_INT("t20 integration_time", s.integration_time, 1124);
    CHECK_INT("t20 analog_gain", s.analog_gain, 61);
    CHECK_INT("t20 max_analog_gain", s.max_analog_gain, 128);
    CHECK_INT("t20 digital_gain", s.digital_gain, 0);
    CHECK_INT("t20 isp_digital_gain", s.isp_digital_gain, 2);
    CHECK_INT("t20 max_isp_digital_gain", s.max_isp_digital_gain, 32);
    CHECK_INT("t20 gain_log2", s.gain_log2, 2);
    CHECK_INT("t20 total_gain", s.total_gain, 1002);
    CHECK_INT("t20 ev_log2", s.ev_log2, 794050);
    CHECK_INT("t20 wb_rgain", s.wb_rgain, 269);
    CHECK_INT("t20 wb_bgain", s.wb_bgain, 265);
    CHECK_INT("t20 wb_color_temp", s.wb_color_temp, 5400);
    CHECK_INT("t20 primary_signal", s.primary_signal, 794050);
    CHECK_INT("t20 parse warnings", parse_warnings(parse_isp_info), 0);

    /* isp_info counts its own failures now, so it needs its own control: the
     * two parsers keep separate counters and one of them being wired up says
     * nothing about the other. */
    write_broken("fixtures/current", "fixtures/broken.txt");
    point_fixture("broken.txt");
    CHECK_INT("t20 broken value -> 1 warning", parse_warnings(parse_isp_info), 1);
    unlink("fixtures/broken.txt");

    /* ---------- T23 gc2083 sample, night mode, IR light only ---------- */
    point_fixture("t23-proc-jz-isp-m0.txt");
    rc = parse_isp(&s);
    CHECK_INT("t23 parse_isp rc", rc, 0);
    CHECK_STR("t23 platform", s.platform, "t31");  /* legacy field set */
    CHECK_STR("t23 isp_mode", s.isp_mode, "Night");
    CHECK_INT("t23 ev_log2", s.ev_log2, 587160);
    CHECK_INT("t23 integration_time", s.integration_time, 281);
    CHECK_INT("t23 max_integration_time", s.max_integration_time, 1346);
    CHECK_INT("t23 wb_rgain", s.wb_rgain, 284);
    CHECK_INT("t23 wb_bgain", s.wb_bgain, 315);
    CHECK_INT("t23 wb_color_temp", s.wb_color_temp, 3436);
    CHECK_INT("t23 primary_signal", s.primary_signal, 587160);
    CHECK_RANGE("t23 brightness_pct", compute_brightness_pct(&s), 52, 56);
    /* The capture the "MAX SENSOR digital gain" warning was first seen on. */
    CHECK_INT("t23 parse warnings", parse_warnings(parse_isp), 0);

    /* ---------- night -> day decision ----------
     * The IR-lit scene above reads 53 %, below a 65 % day threshold. On the
     * same camera IR light alone read 3436 K every time, and lamps that read
     * 48-55 % moved it to 2863 K (warm) and 3766-4536 K. */
    int day_thr = pct_to_raw_ev(65);
    sensor_sample_t lit = s;
    sensor_sample_t bright = s;
    time_t t = 1000;

    lit.wb_color_temp = 2863;
    bright.primary_signal = pct_to_raw_ev(80);

    set_config_defaults();
    g_config.log_level = 0;
    CHECK_INT("default ir_color_temp (off)", g_config.ir_color_temp, 0);
    CHECK_INT("default ir_color_temp_tolerance", g_config.ir_color_temp_tol, 200);
    CHECK_INT("off, IR only: night", night_sample_is_day(&s, day_thr, t), 0);
    CHECK_INT("off, warm lamp: night", night_sample_is_day(&lit, day_thr, t), 0);
    CHECK_INT("off, bright exposure: day", night_sample_is_day(&bright, day_thr, t), 1);

    g_config.ir_color_temp = 3436;
    CHECK_INT("3436, IR only: night", night_sample_is_day(&s, day_thr, t), 0);
    CHECK_INT("3436, warm lamp (2863 K): day", night_sample_is_day(&lit, day_thr, t), 1);
    lit.wb_color_temp = 3766;
    CHECK_INT("3436, cool lamp (3766 K): day", night_sample_is_day(&lit, day_thr, t), 1);
    lit.wb_color_temp = 3636;
    CHECK_INT("3436, +200 K: night", night_sample_is_day(&lit, day_thr, t), 0);
    lit.wb_color_temp = 3637;
    CHECK_INT("3436, +201 K: day", night_sample_is_day(&lit, day_thr, t), 1);
    lit.wb_color_temp = 3236;
    CHECK_INT("3436, -200 K: night", night_sample_is_day(&lit, day_thr, t), 0);
    lit.wb_color_temp = 3235;
    CHECK_INT("3436, -201 K: day", night_sample_is_day(&lit, day_thr, t), 1);
    lit.wb_color_temp = -1;
    CHECK_INT("3436, no color data: night", night_sample_is_day(&lit, day_thr, t), 0);
    lit.wb_color_temp = 2863;
    lit.primary_signal = -1;
    CHECK_INT("3436, warm lamp, no exposure data: day", night_sample_is_day(&lit, day_thr, t), 1);
    lit.primary_signal = s.primary_signal;

    /* ---------- a failed color temperature day pauses the criterion ----------
     * Dusk or a dim lamp: the color temperature says day, but in day mode the
     * exposure is below the night threshold and the camera goes back. */
    t = ct_day_for(t, 60);
    CHECK_INT("failed day: paused", night_sample_is_day(&lit, day_thr, t + 599), 0);
    CHECK_INT("failed day: exposure still counts", night_sample_is_day(&bright, day_thr, t), 1);
    CHECK_INT("failed day: resumes", night_sample_is_day(&lit, day_thr, t + 600), 1);

    t = ct_day_for(t + 600, 600);
    CHECK_INT("held day: not paused", night_sample_is_day(&lit, day_thr, t), 1);

    /* A day the exposure supported is the exposure hysteresis' business. */
    ct_note_switch(MODE_DAY, false, t);
    ct_note_switch(MODE_NIGHT, false, t + 60);
    CHECK_INT("quick exposure night: not paused", night_sample_is_day(&lit, day_thr, t + 60), 1);
    g_config.ir_color_temp = 0;

    /* ---------- EVLog2 scale identity (review item) ----------
     * value = 65536 * log2(lines * gain) with near-identical line times.
     * Verify both dumps match the identity within 1/64 EV step (~1200). */
    double t41_calc = 65536.0 * log2(1065.35 * 1.0);   /* 1024/1024 gain */
    double t31_calc = 65536.0 * log2(104.43 * 1.0);    /* (1+160)/160 gain */
    CHECK_RANGE("t41 EVLog2 identity", (int)(t41_calc + 0.5), 659070 - 1200, 659070 + 1200);
    CHECK_RANGE("t31 EVLog2 identity", (int)(t31_calc + 0.5), 439854 - 1200, 439854 + 1200);

    /* ---------- history file: one write per 60 samples, also once the
     * 300-entry ring is full */
    int writes;
    memset(&g_history, 0, sizeof(g_history));
    writes = history_writes(59);
    CHECK_INT("history: first 59 samples", writes, 0);
    writes = history_writes(1);
    CHECK_INT("history: 60th sample", writes, 1);
    writes = history_writes(240);
    CHECK_INT("history: filling the ring", writes, 4);
    CHECK_INT("history: ring full", g_history.count, HISTORY_MAX_ENTRIES);
    writes = history_writes(600);
    CHECK_INT("history: 600 samples after that", writes, 10);

    unlink("fixtures/current");
    if (failures) {
        printf("\n%d check(s) FAILED\n", failures);
        return 1;
    }
    printf("\nall checks passed\n");
    return 0;
}
