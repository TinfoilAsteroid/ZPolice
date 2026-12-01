/* ./piaccel [--hz 3000000] [--bus 0] [--device 0] [--quiet]
 *     On the Pi: waits for Z-Police (a PI_ACCEL build) to start, marks itself present in the mailbox and does each
 *     frame's city maths, as python3 -m piaccel does.  Needs SPI on (dtparam=spi=on).
 * ./piaccel --pipe
 *     For the tests: the transport over stdin / stdout (pipe.c), one poll for each "P" line read, its result
 *     written as "R <result> <frames> <errors> <ms> <polygons>"; log lines as "L <text>"; "Q" ends it. */
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <time.h>
#ifdef __linux__
#include <unistd.h>
#endif

#include "piaccel.h"

static int quiet, piped;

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

static int run_pipe(void)
{
    PiDebug d = {pipe_open(), 0, 0};
    PiAccel a;
    accel_init(&a, &d, log_line);
    char line[64];
    while (fgets(line, sizeof line, stdin)) {
        if (line[0] == 'Q')
            break;
        if (line[0] != 'P')
            continue;
        PollResult r = accel_poll(&a);
        printf("R %s|%lu|%lu|%.3f|%d\n", poll_name(r), a.frames, a.errors, a.last_ms, a.last_polys);
        fflush(stdout);
        if (r == P_LINK)
            return 1;
    }
    return 0;
}

int main(int argc, char **argv)
{
    long hz = 3000000;
    int bus = 0, device = 0;
    for (int k = 1; k < argc; k++) {
        if (!strcmp(argv[k], "--hz") && k + 1 < argc)
            hz = atol(argv[++k]);
        else if (!strcmp(argv[k], "--bus") && k + 1 < argc)
            bus = atoi(argv[++k]);
        else if (!strcmp(argv[k], "--device") && k + 1 < argc)
            device = atoi(argv[++k]);
        else if (!strcmp(argv[k], "--quiet"))
            quiet = 1;
        else if (!strcmp(argv[k], "--pipe"))
            piped = 1;
        else {
            fprintf(stderr, "usage: %s [--hz N] [--bus N] [--device N] [--quiet] | --pipe\n", argv[0]);
            return 2;
        }
    }
    if (piped)
        return run_pipe();

    Transport *t = spi_open(bus, device, (uint32_t)hz);
    if (!t)
        return 1;
    PiDebug d = {t, 0, 0};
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
    PollResult last = P_LINK;
    for (;;) {
        PollResult r = accel_poll(&a);
        if (r == P_LINK) {
            fprintf(stderr, "the SPI link failed\n");
            return 1;
        }
        if (r != last && (r == P_NO_GAME || r == P_ATTACHED) && !quiet) {
            printf("%s\n", poll_name(r));
            fflush(stdout);
        }
        last = r;
        if (r == P_DONE && a.frames % 50 == 0 && !quiet) {
            printf("%lu frames, last %.1f ms, %d polygons, %lu errors\n", a.frames, a.last_ms, a.last_polys,
                   a.errors);
            fflush(stdout);
        }
        if (r == P_IDLE)
            pause_us(500);
        else if (r == P_NO_GAME)
            pause_us(250000);
    }
}
