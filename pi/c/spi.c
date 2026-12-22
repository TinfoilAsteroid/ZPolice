/* The transport on the Pi: SPI0 (GPIO 8 CE0, 9 MISO, 10 MOSI, 11 SCLK) to the Next's Pi debug interface, through
 * Linux spidev (dtparam=spi=on in config.txt: /dev/spidev0.0).  Mode 0, MSB first, 8 bits; one exchange is one
 * chip select (one SPI_IOC_MESSAGE transfer). */
#include <stdio.h>
#include <stdlib.h>

#include "piaccel.h"

#ifdef __linux__
#include <errno.h>
#include <fcntl.h>
#include <linux/spi/spidev.h>
#include <string.h>
#include <sys/ioctl.h>
#include <unistd.h>

typedef struct {
    Transport t;
    int fd;
    uint32_t hz;
} Spi;

static int spi_exchange(Transport *t, const uint8_t *tx, uint8_t *rx, size_t n)
{
    Spi *s = (Spi *)t;
    struct spi_ioc_transfer x;
    memset(&x, 0, sizeof x);
    x.tx_buf = (unsigned long)tx;
    x.rx_buf = (unsigned long)rx;
    x.len = (uint32_t)n;
    x.speed_hz = t->speed ? t->speed : s->hz;   /* (each exchange its own: reading, writing) */
    x.bits_per_word = 8;
    if (ioctl(s->fd, SPI_IOC_MESSAGE(1), &x) < 0) {
        fprintf(stderr, "spi: %s\n", strerror(errno));
        return -1;
    }
    return 0;
}

#define BATCH_MAX 16
#define BATCH_FAILS 20                   /* groups refused before giving up on them */
/* several in one system call: chip select let go between them (cs_change) */
static int spi_batch(Transport *t, const uint8_t *tx, const size_t *n, int count)
{
    Spi *s = (Spi *)t;
    struct spi_ioc_transfer x[BATCH_MAX];
    static uint8_t rx[MAX_TRANSFER];
    size_t at = 0;
    if (count <= BATCH_MAX && t->batch) {
        memset(x, 0, sizeof x);
        for (int k = 0; k < count; at += n[k++]) {
            x[k].tx_buf = (unsigned long)(tx + at);
            x[k].len = (uint32_t)n[k];
            x[k].speed_hz = t->speed ? t->speed : s->hz;
            x[k].bits_per_word = 8;
            x[k].cs_change = k < count - 1;
        }
        if (ioctl(s->fd, SPI_IOC_MESSAGE(count), x) >= 0)
            return 0;
        static int fails;                /* refused: this group one at a time; given up after BATCH_FAILS */
        if (++fails >= BATCH_FAILS) {
            fprintf(stderr, "spi: %d transfers, %zu bytes at once: %s: one at a time from now on\n", count, at,
                    strerror(errno));
            t->batch = NULL;
        } else
            fprintf(stderr, "spi: %d transfers, %zu bytes at once: %s: these one at a time\n", count, at,
                    strerror(errno));
    }
    at = 0;
    for (int k = 0; k < count; at += n[k++])
        if (spi_exchange(t, tx + at, rx, n[k]))
            return -1;
    return 0;
}

static void spi_close(Transport *t)
{
    Spi *s = (Spi *)t;
    close(s->fd);
    free(s);
}

Transport *spi_open(int bus, int device, uint32_t hz)
{
    char path[32];
    snprintf(path, sizeof path, "/dev/spidev%d.%d", bus, device);
    int fd = open(path, O_RDWR);
    if (fd < 0) {
        fprintf(stderr, "%s: %s (is SPI on? dtparam=spi=on in config.txt)\n", path, strerror(errno));
        return NULL;
    }
    uint8_t mode = SPI_MODE_0, bits = 8;
    if (ioctl(fd, SPI_IOC_WR_MODE, &mode) < 0 || ioctl(fd, SPI_IOC_WR_BITS_PER_WORD, &bits) < 0 ||
        ioctl(fd, SPI_IOC_WR_MAX_SPEED_HZ, &hz) < 0) {
        fprintf(stderr, "%s: setting it up: %s\n", path, strerror(errno));
        close(fd);
        return NULL;
    }
    Spi *s = calloc(1, sizeof *s);
    s->t.exchange = spi_exchange;
    s->t.close = spi_close;
    s->t.batch = spi_batch;
    s->fd = fd;
    s->hz = hz;
    return &s->t;
}

#else

Transport *spi_open(int bus, int device, uint32_t hz)
{
    (void)bus;
    (void)device;
    (void)hz;
    fprintf(stderr, "no spidev here (Linux only): use --pipe for the tests\n");
    return NULL;
}

#endif
