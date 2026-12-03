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
    h->fig_page = r[MB_FIG_PAGE];
    h->zombies_at = w16(r + MB_ZOMBIES_AT);
    h->humans_at = w16(r + MB_HUMANS_AT);
    h->nmon = r[MB_NMON];
    h->zrec = r[MB_ZREC];
    h->human_max = r[MB_HUMAN_MAX];
    h->hrec = r[MB_HREC];
    h->map_ver = r[MB_MAP_VER];
    h->figs_seq = r[MB_FIGS_SEQ];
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
}
