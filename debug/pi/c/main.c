/* ./piaccel [--read-hz 4000000] [--write-hz 11000000] [--hz N] [--bus 0] [--device 0] [--quiet] [--no-cull] [--fill]
 *           [--grey-roofs] [--z80-trig] [--turn-frames 100] [--list-room N]
 *     On the Pi: waits for Z-Police (a PI_ACCEL build) to start, marks itself present in the mailbox and does each
 *     frame's maths and occlusion: the list the Z80 draws has only the polygons that show and the figures not
 *     wholly hidden.  --read-hz, --write-hz: the SPI clock reading from the Next and writing to it (4 and 11 MHz
 *     by default: what a real Next managed reliably; writes go faster), --hz both; the Pi gives the nearest it
 *     can at or below each; --no-strips: the visible polygons whole, not as strips of their own pixels; --no-cull: the whole list
 *     (as python3 -m piaccel); --fill: the Pi
 *     draws the whole view itself and sends it in one pass (32K a frame: a fast link only); --grey-roofs (with
 *     --fill): the roofs grey, to show it's the Pi drawing; --z80-trig: the Z80's sines and cosines and whole
 *     world units (the picture the Z80's own, for the tests) rather than the Pi's own from the fractional heading
 *     and pitch; --turn-frames: comparing (the Next's PI FILL at A/B), the frames drawn each way before the other;
 *     --quiet-frames: quiet, a line of the frame times every so many all the same;
 *     --no-tune: the CPU's clock and this program's priority left alone; --no-batch: one SPI transfer a system call;
 *     --list-room (for the tests): the bytes the view's list may have, what's over sent as pixels;
 *     --no-windows: with --fill, the walls flat, as the Z80 draws them (--true-roofs too: the tests' pictures),
 *     --windows: with them all the same (otherwise as the Next's PI WINDOWS says); --win-far N: the walls with
 *     windows those within N world units (256 a cell) across the ground, whatever PI WINDOWS says (by default
 *     its cells, or 3 cells);
 *     --gap N: with --fill, unchanged pixels up to N bytes between changes sent with them rather than starting
 *     another transfer (by default worked out at the start from what a transfer and a byte take here).
 * ./piaccel --pipe
 *     For the tests: the transport over stdin / stdout (pipe.c), one poll for each "P" line read, its result
 *     written as "R result|frames|errors|ms|polygons|figures|redrawn"; log lines as "L <text>"; "Q" ends it. */
#define _GNU_SOURCE                      /* (syscall) */
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <time.h>
#ifdef __linux__
#include <errno.h>
#include <sched.h>
#include <sys/syscall.h>
#include <unistd.h>
#endif

#include "piaccel.h"

static int quiet, piped, fill, no_cull, grey_roofs, true_roofs, z80_trig, no_strips, no_delta, turn_frames, quiet_frames, list_room, gap, no_tune, no_batch, no_windows, windows, win_far, measure_nv, no_runs;

static void log_line(const char *text)
{
    if (piped) {
        printf("L %s\n", text);
        fflush(stdout);
    } else {
        fprintf(stderr, "%s\n", text);
    }
}

static void pause_us(long us)
{
#ifdef __linux__
    struct timespec ts = {us / 1000000, us % 1000000 * 1000};
    nanosleep(&ts, NULL);                /* (POSIX; usleep isn't, and musl hides it) */
#else
    (void)us;
#endif
}

/* steadier frames: the CPU kept at its full clock, and this program before the others (it sleeps whenever the game
 * is still, so the shell still runs).  Either may be refused: then as it was */
static void tune(void)
{
#ifdef __linux__
    FILE *f = fopen("/sys/devices/system/cpu/cpu0/cpufreq/scaling_governor", "w");
    int clock = f && fputs("performance", f) >= 0;
    if (f && fclose(f))
        clock = 0;
    struct sched_param p;
    memset(&p, 0, sizeof p);
    p.sched_priority = 10;               /* (under the kernel's own SPI interrupt thread, 50) */
    long r = syscall(SYS_sched_setscheduler, 0, SCHED_FIFO, &p);     /* (musl's own only says ENOSYS) */
    fprintf(stderr, "tuning: the CPU's full clock %s, real-time priority %s\n", clock ? "on" : "refused",
            r == 0 ? "on" : "refused");
#endif
}

/* writes sent together, tried once in the mailbox's list (only the Pi writes it, before the first frame) and read
 * back: 0 the link failed.  Not right: one at a time from now on */
static int try_batch(PiDebug *d)
{
    uint32_t at = page_address(MAILBOX_PAGE, MB_LIST);
    uint8_t one[4] = {0x5A, 0xC3, 0x0F, 0x81}, two[4] = {0x99, 0x3C, 0xE7, 0x18}, got[24];
    if (!d->t->batch)
        return 1;
    memset(got, 0, sizeof got);
    if (dbg_write_sram(d, at, got, sizeof got) || dbg_queue_sram(d, at, one, 4) || dbg_queue_sram(d, at + 16, two, 4) ||
        dbg_flush(d) || dbg_read_sram(d, at, got, sizeof got))
        return 0;
    int good = !memcmp(got, one, 4) && !memcmp(got + 16, two, 4);
    for (int k = 4; k < 16; k++)
        good &= !got[k];
    if (!good)
        d->t->batch = NULL;
    fprintf(stderr, "SPI writes sent together: %s\n", !good ? "no good here, one at a time" :
            d->t->batch ? "on" : "refused");
    return 1;
}

static double clock_us(void)
{
#if defined(__linux__) && defined(CLOCK_MONOTONIC)
    struct timespec ts;
    clock_gettime(CLOCK_MONOTONIC, &ts);
    return ts.tv_sec * 1e6 + ts.tv_nsec / 1e3;
#else
    return clock() * 1e6 / CLOCKS_PER_SEC;    /* (the tests' build: never timed) */
#endif
}

/* The gap worth sending rather than starting another transfer: what one costs over its bytes, in bytes.  Timed as
 * the view's pixels go (dbg_queue_sram, 16 to a flush): 16 writes of 1 byte, then of 1 + EXTRA, each the quickest
 * of a few tries, into the mailbox's list (unused until a frame's DoneSeq says it's there).  GAP_DEFAULT if the
 * times make no sense. */
static int measure_gap(PiDebug *d)
{
    enum { N = 16, EXTRA = 128, TRIES = 8 };
    static uint8_t zero[1 + EXTRA];
    uint32_t at = page_address(MAILBOX_PAGE, MB_LIST);
    double best[2] = {1e9, 1e9};
    for (int t = 0; t < TRIES; t++)
        for (int s = 0; s < 2; s++) {
            size_t len = s ? 1 + EXTRA : 1;
            double t0 = clock_us();
            for (int k = 0; k < N; k++)
                if (dbg_queue_sram(d, at + (uint32_t)(k * len), zero, len))
                    return GAP_DEFAULT;
            if (dbg_flush(d))
                return GAP_DEFAULT;
            double us = clock_us() - t0;
            if (us < best[s])
                best[s] = us;
        }
    double byte = (best[1] - best[0]) / (N * EXTRA), each = best[0] / N - 7 * byte;
    int g = byte > 0 && each > 0 ? (int)(each / byte + 0.5) : GAP_DEFAULT;
    if (g < GAP_MIN)
        g = GAP_MIN;
    if (g > GAP_MAX)
        g = GAP_MAX;
    fprintf(stderr, "the gap sent over: %d bytes (a transfer %.1f us, a byte %.2f us)\n", g, each, byte);
    return g;
}

static int run_pipe(void)
{
    PiDebug d = {pipe_open(), 0, 0, 0, 0, 0, 0};
    PiAccel a;
    accel_init(&a, &d, log_line);
    a.fill = fill;
    a.cull = !no_cull;
    a.grey_roofs = grey_roofs;
    a.true_roofs = true_roofs;
    a.win_force = windows ? 1 : no_windows || true_roofs ? 0 : -1;
    a.windows = a.win_force != 0;
    a.measure = measure_nv;
    a.runs = !no_runs;
    if (win_far > 0) {
        a.win_far = win_far;
        a.win_far_set = 1;
    }
    a.delta = !no_delta;
    a.own_trig = !z80_trig;
    a.strips = !no_strips;
    a.quiet = quiet;
    if (turn_frames > 0)
        a.turn_frames = turn_frames;
    if (quiet_frames > 0)
        a.quiet_frames = quiet_frames;
    if (list_room > 0 && list_room < a.list_room)
        a.list_room = list_room;
    if (gap > 0)
        a.gap = gap;
    char line[64];
    while (fgets(line, sizeof line, stdin)) {
        if (line[0] == 'Q')
            break;
        if (line[0] != 'P')
            continue;
        PollResult r = accel_poll(&a);
        printf("R %s|%lu|%lu|%.3f|%d|%d|%d|%lu\n", poll_name(r), a.frames, a.errors, a.last_ms, a.last_polys,
               a.last_figs, a.last_redo, a.last_sent);
        fflush(stdout);
        if (r == P_LINK)
            return 1;
    }
    return 0;
}

int main(int argc, char **argv)
{
    long read_hz = 4000000, write_hz = 11000000;    /* (what a real Next managed reliably, 2026-12) */
    int bus = 0, device = 0;
    for (int k = 1; k < argc; k++) {
        if (!strcmp(argv[k], "--hz") && k + 1 < argc)
            read_hz = write_hz = atol(argv[++k]);
        else if (!strcmp(argv[k], "--read-hz") && k + 1 < argc)
            read_hz = atol(argv[++k]);
        else if (!strcmp(argv[k], "--write-hz") && k + 1 < argc)
            write_hz = atol(argv[++k]);
        else if (!strcmp(argv[k], "--bus") && k + 1 < argc)
            bus = atoi(argv[++k]);
        else if (!strcmp(argv[k], "--device") && k + 1 < argc)
            device = atoi(argv[++k]);
        else if (!strcmp(argv[k], "--turn-frames") && k + 1 < argc)
            turn_frames = atoi(argv[++k]);
        else if (!strcmp(argv[k], "--quiet-frames") && k + 1 < argc)
            quiet_frames = atoi(argv[++k]);
        else if (!strcmp(argv[k], "--list-room") && k + 1 < argc)
            list_room = atoi(argv[++k]);
        else if (!strcmp(argv[k], "--gap") && k + 1 < argc)
            gap = atoi(argv[++k]);
        else if (!strcmp(argv[k], "--quiet"))
            quiet = 1;
        else if (!strcmp(argv[k], "--no-tune"))
            no_tune = 1;
        else if (!strcmp(argv[k], "--no-batch"))
            no_batch = 1;
        else if (!strcmp(argv[k], "--pipe"))
            piped = 1;
        else if (!strcmp(argv[k], "--fill"))
            fill = 1;
        else if (!strcmp(argv[k], "--no-fill"))
            fill = 0;                    /* (the default now) */
        else if (!strcmp(argv[k], "--no-cull"))
            no_cull = 1;
        else if (!strcmp(argv[k], "--no-strips"))
            no_strips = 1;
        else if (!strcmp(argv[k], "--no-delta"))
            no_delta = 1;
        else if (!strcmp(argv[k], "--grey-roofs"))
            grey_roofs = 1;
        else if (!strcmp(argv[k], "--true-roofs"))
            true_roofs = 1;
        else if (!strcmp(argv[k], "--no-windows"))
            no_windows = 1;
        else if (!strcmp(argv[k], "--measure-nv"))
            measure_nv = 1;
        else if (!strcmp(argv[k], "--no-runs"))
            no_runs = 1;
        else if (!strcmp(argv[k], "--windows"))
            windows = 1;
        else if (!strcmp(argv[k], "--win-far") && k + 1 < argc)
            win_far = atoi(argv[++k]);
        else if (!strcmp(argv[k], "--z80-trig"))
            z80_trig = 1;
        else {
            fprintf(stderr, "usage: %s [--read-hz N] [--write-hz N] [--hz N] [--bus N] [--device N] [--quiet] [--no-cull] [--no-strips] [--no-delta] [--fill] [--grey-roofs] "
                    "[--true-roofs] [--z80-trig] [--turn-frames N] [--quiet-frames N] [--list-room N] "
                    "[--gap N] [--no-windows] [--windows] [--win-far N] [--no-tune] [--no-batch] [--no-runs] [--measure-nv] [--pipe]\n", argv[0]);
            return 2;
        }
    }
    if (piped)
        return run_pipe();

    Transport *t = spi_open(bus, device, (uint32_t)(read_hz > write_hz ? read_hz : write_hz));
    if (!t)
        return 1;
    PiDebug d = {t, 0, 0, 0, 0, (uint32_t)read_hz, (uint32_t)write_hz};
    /* The Next's side answers only once NextReg $A0 bit 1 is set (Z-Police's pi_init does it at start-up); until
     * then every byte comes back 0, so a version of 0 with no capabilities means "not on yet", not "no such core":
     * wait for it.  Capabilities, bit 7 to 0: hotkeys, CPU registers, BRAM, pause, SRAM, NextReg write, NextReg
     * read, system. */
    int version, caps, waited = 0;
    for (;;) {
        if (dbg_version(&d, &version, &caps))
            return 1;
        if (version || caps)
            break;
        if (!waited && !quiet) {
            printf("waiting for the Next's Pi debug interface (NextReg $A0 bit 1: the game turns it on)\n");
            fflush(stdout);
        }
        waited = 1;
        pause_us(250000);
    }
    if (!quiet) {
        printf("Pi debug interface version %d, capabilities %02X\n", version, caps);
        fflush(stdout);
    }
    if (!(caps & 0x08)) {
        fprintf(stderr, "the Pi debug interface answers (version %d, capabilities %02X) but without SRAM access "
                "(capability bit 3): check the core (3.02.04 or later) and the SPI wiring\n", version, caps);
        return 1;
    }
    PiAccel a;
    accel_init(&a, &d, log_line);
    a.fill = fill;
    a.cull = !no_cull;
    a.grey_roofs = grey_roofs;
    a.true_roofs = true_roofs;
    a.win_force = windows ? 1 : no_windows || true_roofs ? 0 : -1;
    a.windows = a.win_force != 0;
    a.measure = measure_nv;
    a.runs = !no_runs;
    if (win_far > 0) {
        a.win_far = win_far;
        a.win_far_set = 1;
    }
    a.delta = !no_delta;
    a.own_trig = !z80_trig;
    a.strips = !no_strips;
    a.quiet = quiet;
    if (turn_frames > 0)
        a.turn_frames = turn_frames;
    if (quiet_frames > 0)
        a.quiet_frames = quiet_frames;
    if (list_room > 0 && list_room < a.list_room)
        a.list_room = list_room;
    if (!no_tune)
        tune();
    if (no_batch)
        t->batch = NULL;
    if (!try_batch(&d))
        return 1;
    a.gap = gap > 0 ? gap : measure_gap(&d);
    PollResult last = P_LINK;
    int still = 0;                       /* polls running with nothing to do */
    for (;;) {
        PollResult r = accel_poll(&a);
        if (r == P_LINK) {
            fprintf(stderr, "the SPI link failed\n");
            return 1;
        }
        if (r != last && (r == P_NO_GAME || r == P_ATTACHED) && !a.quiet) {
            printf("%s\n", poll_name(r));
            fflush(stdout);
        }
        last = r;
        if (r != P_IDLE && r != P_WAITING)
            still = 0;
        else if (still < 100000)
            still++;
        /* between frames, a poll every 0.2 ms or so; the game paused (a menu, even half way through a frame):
         * asleep most of the time, or at real-time priority the shell would never run */
        if (r == P_IDLE)
            pause_us(still < 300 ? 100 : 1000);
        else if (r == P_WAITING && still > 300)
            pause_us(1000);
        else if (r == P_NO_GAME)
            pause_us(250000);
    }
}
