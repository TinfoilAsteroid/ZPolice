/* The Pi debug interface's commands (protocol.py): each is one exchange, every byte sent clocking one back. */
#include <stdlib.h>
#include <string.h>

#include "piaccel.h"

uint32_t page_address(unsigned page, unsigned offset)
{
    return SRAM_BASE + page * 0x2000u + offset;
}

static uint8_t txb[MAX_TRANSFER], rxb[MAX_TRANSFER];

static int x(PiDebug *d, size_t n, uint32_t hz)
{
    d->t->speed = hz;
    d->commands++;
    d->bytes += n;
    if (txb[0] == CMD_SRAM_W)
        d->wr_bytes += n;
    else
        d->rd_bytes += n;
    return d->t->exchange(d->t, txb, rxb, n);
}

int dbg_version(PiDebug *d, int *version, int *caps)
{
    memset(txb, 0, 4);
    txb[0] = CMD_VERSION;
    if (x(d, 4, d->read_hz))
        return -1;
    *version = rxb[2] >> 4;
    *caps = rxb[3];
    return 0;
}

static void addr6(uint8_t cmd, uint32_t a, size_t k)
{
    txb[0] = cmd;
    txb[1] = a >> 16 & 0x1F;
    txb[2] = a >> 8 & 0xFF;
    txb[3] = a & 0xFF;
    txb[4] = k >> 8 & 0xFF;
    txb[5] = k & 0xFF;
}

int dbg_read_sram(PiDebug *d, uint32_t addr, uint8_t *out, size_t n)
{
    const size_t step = MAX_TRANSFER - 7;
    while (n > 0) {
        size_t k = n < step ? n : step;
        addr6(CMD_SRAM_R, addr, k);
        memset(txb + 6, 0, k + 1);
        if (x(d, k + 7, d->read_hz))
            return -1;
        memcpy(out, rxb + 7, k);
        out += k;
        addr += k;
        n -= k;
    }
    return 0;
}

int dbg_write_sram(PiDebug *d, uint32_t addr, const uint8_t *data, size_t n)
{
    const size_t step = MAX_TRANSFER - 6;
    for (size_t s = 0; s < n; s += step) {
        size_t k = n - s < step ? n - s : step;
        addr6(CMD_SRAM_W, addr + s, k);
        memcpy(txb + 6, data + s, k);
        if (x(d, k + 6, d->write_hz))
            return -1;
    }
    return 0;
}

/* ---- writes sent together: each still its own chip select ---- */
#define QUEUE_MAX 16
static uint8_t qb[MAX_TRANSFER];
#define Q_ALIGN 128                      /* spidev rounds each transfer in one call up to the DMA alignment (64 or
                                          * 128 bytes on ARM) before checking the total against its 4096 bufsiz */
#define Q_COST(n) (((n) + Q_ALIGN - 1) & ~(size_t)(Q_ALIGN - 1))
static size_t q_n[QUEUE_MAX], q_len, q_cost;
static int q_count;

int dbg_flush(PiDebug *d)
{
    int count = q_count;
    size_t at = 0;
    q_count = 0;
    if (!count)
        return 0;
    if (d->t->batch && count > 1) {
        d->t->speed = d->write_hz;
        d->commands += (unsigned long)count;
        d->bytes += q_len;
        d->wr_bytes += q_len;
        return d->t->batch(d->t, qb, q_n, count);
    }
    for (int k = 0; k < count; at += q_n[k++]) {
        memcpy(txb, qb + at, q_n[k]);
        if (x(d, q_n[k], d->write_hz))
            return -1;
    }
    return 0;
}

int dbg_queue_sram(PiDebug *d, uint32_t addr, const uint8_t *data, size_t n)
{
    if (!q_count)
        q_len = q_cost = 0;
    if ((q_count == QUEUE_MAX || q_len + n + 6 > sizeof qb || q_cost + Q_COST(n + 6) > sizeof qb) && dbg_flush(d))
        return -1;
    if (!q_count)
        q_len = q_cost = 0;
    if (n + 6 > sizeof qb)
        return dbg_write_sram(d, addr, data, n);
    addr6(CMD_SRAM_W, addr, n);
    memcpy(qb + q_len, txb, 6);
    memcpy(qb + q_len + 6, data, n);
    q_n[q_count++] = n + 6;
    q_len += n + 6;
    q_cost += Q_COST(n + 6);
    return 0;
}

static int s16(int v)
{
    return v & 0x8000 ? v - 0x10000 : v;
}

static int w16(const uint8_t *p)
{
    return p[0] | p[1] << 8;
}

void header_read(Header *h, const uint8_t *r)
{
    h->view_r = r[MB_VIEW_R];
    h->map_page = r[MB_MAP_PAGE];
    h->map_at = w16(r + MB_MAP_AT);
    h->col_at = w16(r + MB_COL_AT);
    h->grid = r[MB_GRID];
    h->view_h = r[MB_VIEW_H];
    h->view_cy = r[MB_VIEW_CY];
    h->nr = r[MB_NEAR];
    h->vd = r[MB_VOID];
    h->flags = r[MB_FLAGS];
    h->horizon = r[MB_HORIZON];
    h->canvas_page = r[MB_CANVAS_PAGE];
    h->grey = r[MB_GREY];
    h->sky = r[MB_SKY];
    h->ground = r[MB_GROUND];
    h->dot = r[MB_DOT];
    h->dot_r = r[MB_DOT_R];
    h->map_ver = r[MB_MAP_VER];
    h->cleared = r[MB_CLEARED];
    h->figs_seq = r[MB_FIGS_SEQ];
    h->figs_len = w16(r + MB_FIGS_LEN);
    memcpy(h->anims, r + MB_ANIMS, sizeof h->anims);
    const uint8_t *c = r + MB_CAMERA;
    h->cam_x = c[0] | c[1] << 8 | (uint32_t)c[2] << 16;
    h->cam_z = c[3] | c[4] << 8 | (uint32_t)c[5] << 16;
    h->cam_y = s16(c[6] | c[7] << 8);
    h->yaw = c[9];
    h->yaw_frac = c[8];
    h->pitch_frac = c[10];
    h->pitch = c[11] & 0x80 ? c[11] - 256 : c[11];
    h->sin_y = s16(w16(r + MB_TRIG));
    h->cos_y = s16(w16(r + MB_TRIG + 2));
    h->sin_p = s16(w16(r + MB_TRIG + 4));
    h->cos_p = s16(w16(r + MB_TRIG + 6));
    for (int k = 0; k < 32; k++)
        h->htab[k] = s16(w16(r + MB_HTAB + 2 * k));
    h->vision = r[MB_VISION];
    h->light = r[MB_LIGHT];
}
