/*
 * dvi_mon1.c - BSP driver for the DVI_Mon1 IP. See dvi_mon1.h for the register map and usage.
 */
#include <stdarg.h>
#include <stdio.h>
#include "dvi_mon1.h"

#define REG(d, off)  (*(volatile uint32_t *)((uintptr_t)((d)->base) + (off)))

uint32_t dvi_mon1_read_reg(const dvi_mon1_t *d, uint32_t offset)
{
    return REG(d, offset);
}

void dvi_mon1_write_reg(const dvi_mon1_t *d, uint32_t offset, uint32_t value)
{
    REG(d, offset) = value;
}

uint32_t dvi_mon1_get_id(const dvi_mon1_t *d)
{
    return REG(d, DVI_MON1_REG_ID);
}

uint32_t dvi_mon1_status(const dvi_mon1_t *d)
{
    return REG(d, DVI_MON1_REG_STATUS);
}

int dvi_mon1_wait_idle(const dvi_mon1_t *d)
{
    uint32_t n;
    for (n = 0; n < DVI_MON1_TIMEOUT; n++) {
        if ((REG(d, DVI_MON1_REG_STATUS) & DVI_MON1_STATUS_BUSY) == 0u)
            return 1;
    }
    return 0;
}

int dvi_mon1_clear_overrun(const dvi_mon1_t *d)
{
    REG(d, DVI_MON1_REG_STATUS) = DVI_MON1_STATUS_OVERRUN;
    return 1;
}

int dvi_mon1_overrun(const dvi_mon1_t *d)
{
    return (REG(d, DVI_MON1_REG_STATUS) & DVI_MON1_STATUS_OVERRUN) ? 1 : 0;
}

int dvi_mon1_video_locked(const dvi_mon1_t *d)
{
    return (REG(d, DVI_MON1_REG_STATUS) & DVI_MON1_STATUS_LOCK) ? 1 : 0;
}

void dvi_mon1_wait_vblank(const dvi_mon1_t *d)
{
    uint32_t n;
    /* wait for the end of a running blanking period, then for the start of the next one */
    for (n = 0; n < DVI_MON1_TIMEOUT * 4u; n++)
        if ((REG(d, DVI_MON1_REG_STATUS) & DVI_MON1_STATUS_VBLANK) == 0u) break;
    for (n = 0; n < DVI_MON1_TIMEOUT * 8u; n++)
        if (REG(d, DVI_MON1_REG_STATUS) & DVI_MON1_STATUS_VBLANK) break;
}

int dvi_mon1_init(dvi_mon1_t *d, uint32_t base)
{
    if (d == NULL)
        return 0;
    d->base = base;
    if (REG(d, DVI_MON1_REG_ID) != DVI_MON1_ID_VALUE)
        return 0;
    REG(d, DVI_MON1_REG_STATUS) = DVI_MON1_STATUS_OVERRUN;
    REG(d, DVI_MON1_REG_CONTROL) = DVI_MON1_CTRL_RESET;
    /* the colours keep the values chosen in the IP options (COLOR reset value) */
    {
        uint32_t info = REG(d, DVI_MON1_REG_INFO);
        d->cols       = info & 0xFFu;
        d->rows       = (info >> 8) & 0xFFu;
        d->pix_double = (int)((info >> 16) & 1u);
        d->font_c64   = (int)((info >> 17) & 1u);
        d->border     = (int)((info >> 19) & 1u);
        if (d->cols == 0u || d->rows == 0u) {          /* older IP without INFO register */
            d->cols = DVI_MON1_COLS;
            d->rows = DVI_MON1_ROWS;
        }
    }
    return dvi_mon1_clear(d);
}

int dvi_mon1_display(const dvi_mon1_t *d, int on)
{
    uint32_t c = REG(d, DVI_MON1_REG_CONTROL);
    c = on ? (c | DVI_MON1_CTRL_DISP_EN) : (c & ~DVI_MON1_CTRL_DISP_EN);
    REG(d, DVI_MON1_REG_CONTROL) = c;
    return 1;
}

int dvi_mon1_cursor(const dvi_mon1_t *d, int on, int blink)
{
    uint32_t c = REG(d, DVI_MON1_REG_CONTROL) & DVI_MON1_CTRL_DISP_EN;
    if (on)    c |= DVI_MON1_CTRL_CURSOR_EN;
    if (blink) c |= DVI_MON1_CTRL_BLINK;
    REG(d, DVI_MON1_REG_CONTROL) = c;
    return 1;
}

int dvi_mon1_set_colors(const dvi_mon1_t *d, uint16_t fg, uint16_t bg)
{
    REG(d, DVI_MON1_REG_COLOR) = DVI_MON1_COLORS(fg, bg);
    return 1;
}

int dvi_mon1_set_fg(const dvi_mon1_t *d, uint16_t fg)
{
    uint32_t v = REG(d, DVI_MON1_REG_COLOR);
    REG(d, DVI_MON1_REG_COLOR) = (v & 0xFFFF0000u) | fg;
    return 1;
}

int dvi_mon1_set_bg(const dvi_mon1_t *d, uint16_t bg)
{
    uint32_t v = REG(d, DVI_MON1_REG_COLOR);
    REG(d, DVI_MON1_REG_COLOR) = (v & 0x0000FFFFu) | ((uint32_t)bg << 16);
    return 1;
}

uint32_t dvi_mon1_get_colors(const dvi_mon1_t *d)
{
    return REG(d, DVI_MON1_REG_COLOR);
}
int dvi_mon1_set_border(const dvi_mon1_t *d, uint16_t rgb565)
{
    REG(d, DVI_MON1_REG_BORDER) = rgb565;
    return 1;
}

uint16_t dvi_mon1_get_border(const dvi_mon1_t *d)
{
    return (uint16_t)(REG(d, DVI_MON1_REG_BORDER) & 0xFFFFu);
}

int dvi_mon1_clear(const dvi_mon1_t *d)
{
    if (!dvi_mon1_wait_idle(d)) return 0;
    REG(d, DVI_MON1_REG_COMMAND) = DVI_MON1_CMD_CLEAR;
    return dvi_mon1_wait_idle(d);
}

int dvi_mon1_home(const dvi_mon1_t *d)
{
    if (!dvi_mon1_wait_idle(d)) return 0;
    REG(d, DVI_MON1_REG_COMMAND) = DVI_MON1_CMD_HOME;
    return dvi_mon1_wait_idle(d);
}

int dvi_mon1_set_cursor(const dvi_mon1_t *d, unsigned col, unsigned row)
{
    if (col >= d->cols || row >= d->rows) return 0;
    if (!dvi_mon1_wait_idle(d)) return 0;
    REG(d, DVI_MON1_REG_CURSOR) = (row << 8) | col;
    return 1;
}

int dvi_mon1_get_cursor(const dvi_mon1_t *d, unsigned *col, unsigned *row)
{
    uint32_t v = REG(d, DVI_MON1_REG_CURSOR);
    if (col) *col = v & 0x7Fu;
    if (row) *row = (v >> 8) & 0x7Fu;
    return 1;
}

uint32_t dvi_mon1_scroll_top(const dvi_mon1_t *d)
{
    return REG(d, DVI_MON1_REG_SCROLL) & 0x7Fu;
}

int dvi_mon1_putc(const dvi_mon1_t *d, char c)
{
    if (!dvi_mon1_wait_idle(d)) return 0;
    REG(d, DVI_MON1_REG_CHAR) = (uint8_t)c;
    return 1;
}

int dvi_mon1_write(const dvi_mon1_t *d, const char *s, size_t len)
{
    while (len > 0u) {
        size_t n = (len > DVI_MON1_MAXLEN) ? DVI_MON1_MAXLEN : len;
        uint32_t w;
        size_t i, j;
        if (!dvi_mon1_wait_idle(d)) return 0;
        for (i = 0; i < n; i += 4u) {          /* pack four characters per APB word, little endian */
            w = 0u;
            for (j = 0; j < 4u && (i + j) < n; j++)
                w |= (uint32_t)(uint8_t)s[i + j] << (8u * j);
            REG(d, DVI_MON1_REG_TXBUF + i) = w;     /* i is a multiple of 4: word i/4 */
        }
        REG(d, DVI_MON1_REG_SEND) = (uint32_t)n;
        s   += n;
        len -= n;
    }
    return 1;
}

int dvi_mon1_puts(const dvi_mon1_t *d, const char *s)
{
    size_t n = 0u;
    if (s == NULL) return 0;
    while (s[n] != '\0') n++;
    return dvi_mon1_write(d, s, n);
}

int dvi_mon1_newline(const dvi_mon1_t *d)
{
    static const char crlf[2] = { DVI_MON1_CR, DVI_MON1_LF };
    return dvi_mon1_write(d, crlf, 2u);
}

int dvi_mon1_puts_at(const dvi_mon1_t *d, unsigned col, unsigned row, const char *s)
{
    if (!dvi_mon1_set_cursor(d, col, row)) return 0;
    return dvi_mon1_puts(d, s);
}

int dvi_mon1_printf(const dvi_mon1_t *d, const char *fmt, ...)
{
    char buf[128];
    int  n;
    va_list ap;
    va_start(ap, fmt);
    n = vsnprintf(buf, sizeof buf, fmt, ap);
    va_end(ap);
    if (n < 0) return 0;
    if ((size_t)n >= sizeof buf) n = (int)sizeof buf - 1;
    return dvi_mon1_write(d, buf, (size_t)n);
}

int dvi_mon1_clear_line(const dvi_mon1_t *d, unsigned row)
{
    /* one row of blanks in one transfer. The last blank of a row moves the cursor to the next row, and on the
       last row that would scroll the screen, so the last row gets one blank less (its last cell keeps its character). */
    static const char blanks[DVI_MON1_MAX_COLS + 1u] =
        "                                                                                          ";
    if (!dvi_mon1_set_cursor(d, 0u, row)) return 0;
    if (!dvi_mon1_write(d, blanks, (row == d->rows - 1u) ? (d->cols - 1u) : d->cols)) return 0;
    return dvi_mon1_set_cursor(d, 0u, row);
}