/*
 * dvi_mon1.h - BSP driver for the DVI_Mon1 IP (80 x 60, 40 x 30, 90 x 60 or 70 x 50 text monitor on DVI)
 *
 * Register map (APB, 32-bit words, see sys_platform.h for the base address):
 *  0x00 ID       RO  0x44564D31
 *  0x04 STATUS   RW  [0] BUSY  [1] OVERRUN (write 1 to clear)  [2] VBLANK  [3] LOCK
 *  0x08 CONTROL  RW  [0] DISP_EN  [1] CURSOR_EN  [2] CURSOR_BLINK     reset 0x7
 *  0x0C CURSOR   RW  [6:0] COL  [14:8] ROW
 *  0x10 COMMAND  WO  [0] CLEAR  [1] HOME
 *  0x14 SEND     RW  [6:0] N, start processing N bytes (1..80) of TXBUF
 *  0x18 CHAR     WO  [7:0] send one character
 *  0x1C SCROLL   RO  [6:0] TOP
 *  0x20 COLOR    RW  [15:0] character (foreground) RGB565, [31:16] background RGB565, reset 0x000007E0
 *  0x40..0x8F TXBUF  WO  twenty words, four characters per word, little endian
 *
 * Screen: 80 x 60, 40 x 30 or 90 x 60 characters (IP option, read from INFO), 8 x 8 pixel cells (16 x 16 screen pixels when 40 x 30),
 * Characters 0x20..0x7E are shown. CR (0x0D) goes to column 0, LF (0x0A) one line down with
 * scroll at the bottom. Other codes are reserved and ignored.
 *
 * Return value convention: 1 = success, 0 = failure (timeout, bad argument or wrong ID).
 * Every wait is bounded (DVI_MON1_TIMEOUT polls of STATUS).
 *
 * Usage:
 *     dvi_mon1_t mon;
 *     if (!dvi_mon1_init(&mon, DVI_MON1_DEFAULT_BASE)) printf("no DVI_Mon1\n");
 *     dvi_mon1_puts(&mon, "Hello\r\n");
 *     dvi_mon1_printf(&mon, "count=%d\r\n", 42);
 */
#ifndef DVI_MON1_H_
#define DVI_MON1_H_

#include <stdint.h>
#include <stddef.h>

/* ---- base address: take it from sys_platform.h when the BSP generator defined it ---- */
#include "sys_platform.h"
#if defined(DVI_MON1_INST_BASE_ADDR)
#define DVI_MON1_DEFAULT_BASE  DVI_MON1_INST_BASE_ADDR
#elif defined(DVI_MON1_0_INST_BASE_ADDR)
#define DVI_MON1_DEFAULT_BASE  DVI_MON1_0_INST_BASE_ADDR
#elif defined(DVI0_INST_BASE_ADDR)
#define DVI_MON1_DEFAULT_BASE  DVI0_INST_BASE_ADDR
#elif defined(DVI_MON10_INST_BASE_ADDR)
#define DVI_MON1_DEFAULT_BASE  DVI_MON10_INST_BASE_ADDR
#else
#define DVI_MON1_DEFAULT_BASE  0x10000800u   /* address map of this project */
#endif

/* ---- register offsets ---- */
#define DVI_MON1_REG_ID        0x00u
#define DVI_MON1_REG_STATUS    0x04u
#define DVI_MON1_REG_CONTROL   0x08u
#define DVI_MON1_REG_CURSOR    0x0Cu
#define DVI_MON1_REG_COMMAND   0x10u
#define DVI_MON1_REG_SEND      0x14u
#define DVI_MON1_REG_CHAR      0x18u
#define DVI_MON1_REG_SCROLL    0x1Cu
#define DVI_MON1_REG_COLOR     0x20u
#define DVI_MON1_REG_INFO      0x24u            /* [7:0] columns, [15:8] rows, [16] 40x30 mode, [17] C64 font, [18] 90x60 mode, [19] 70x50 mode with border */
#define DVI_MON1_REG_BORDER    0x28u            /* [15:0] border colour RGB565 (70x50 screen only) */
#define DVI_MON1_REG_TXBUF     0x40u

#define DVI_MON1_ID_VALUE      0x44564D31u

/* STATUS bits */
#define DVI_MON1_STATUS_BUSY     (1u << 0)
#define DVI_MON1_STATUS_OVERRUN  (1u << 1)
#define DVI_MON1_STATUS_VBLANK   (1u << 2)
#define DVI_MON1_STATUS_LOCK     (1u << 3)

/* CONTROL bits */
#define DVI_MON1_CTRL_DISP_EN    (1u << 0)
#define DVI_MON1_CTRL_CURSOR_EN  (1u << 1)
#define DVI_MON1_CTRL_BLINK      (1u << 2)
#define DVI_MON1_CTRL_RESET      0x7u

/* COMMAND bits */
#define DVI_MON1_CMD_CLEAR       (1u << 0)
#define DVI_MON1_CMD_HOME        (1u << 1)

/* ---- colours: RGB565 (red [15:11], green [10:5], blue [4:0]) ---- */
#define DVI_MON1_RGB565(r, g, b) \
    ((uint16_t)((((uint16_t)(r) & 0xF8u) << 8) | (((uint16_t)(g) & 0xFCu) << 3) | (((uint16_t)(b) & 0xF8u) >> 3)))
#define DVI_MON1_COLORS(fg, bg)  ((((uint32_t)(bg) & 0xFFFFu) << 16) | ((uint32_t)(fg) & 0xFFFFu))
#define DVI_MON1_COLOR_RESET     0x000007E0u            /* green on black */

#define DVI_MON1_BLACK           0x0000u
#define DVI_MON1_WHITE           0xFFFFu
#define DVI_MON1_GRAY            0x8410u                /* mid gray (128, 128, 128) */
#define DVI_MON1_LIGHT_GRAY      0xC618u
#define DVI_MON1_DARK_GRAY       0x4208u
#define DVI_MON1_RED             0xF800u
#define DVI_MON1_GREEN           0x07E0u
#define DVI_MON1_BLUE            0x001Fu
#define DVI_MON1_YELLOW          0xFFE0u
#define DVI_MON1_CYAN            0x07FFu
#define DVI_MON1_MAGENTA         0xF81Fu
#define DVI_MON1_ORANGE          0xFD20u
#define DVI_MON1_AMBER           0xFDC0u                /* classic amber monitor phosphor (255, 184, 0) */
#define DVI_MON1_DARK_GREEN      0x0320u                /* dim green (0, 100, 0) */
#define DVI_MON1_LIGHT_GREEN     0x87F0u                /* (128, 255, 128) */
#define DVI_MON1_NAVY            0x0010u
#define DVI_MON1_C64_BLUE        0x2973u                /* IP option "Blue" (dark blue background of the C64 look) */
#define DVI_MON1_C64_LIGHT_BLUE  0x737Du                /* IP option "Light Blue" */
/* geometry and limits: DVI_MON1_COLS / DVI_MON1_ROWS are the largest screen (80 x 60, option "80x60");
   the real size of the IP instance is read from the INFO register into dvi_mon1_t (cols, rows). */
#define DVI_MON1_MAX_COLS        90u     /* largest screen (option 90x60) */
#define DVI_MON1_MAX_ROWS        60u
#define DVI_MON1_COLS            80u
#define DVI_MON1_ROWS            60u
#define DVI_MON1_MAXLEN          80u     /* characters per hardware transfer (one full line) */
#define DVI_MON1_TIMEOUT         200000u /* polls of STATUS before a wait gives up */

/* control characters */
#define DVI_MON1_CR              0x0D
#define DVI_MON1_LF              0x0A

typedef struct {
    uint32_t base;                       /* base address of the register block */
    unsigned cols;                       /* characters per row of this IP instance (80 or 40) */
    unsigned rows;                       /* character rows (60 or 30) */
    int      pix_double;                 /* 1 = 40 x 30 screen, double pixels */
    int      font_c64;                   /* 1 = C64 style font */
    int      border;                     /* 1 = 70 x 50 screen inside a passive border */
} dvi_mon1_t;

/* ---- register access ---- */
uint32_t dvi_mon1_read_reg(const dvi_mon1_t *d, uint32_t offset);
void     dvi_mon1_write_reg(const dvi_mon1_t *d, uint32_t offset, uint32_t value);

/* ---- setup and status ---- */
int      dvi_mon1_init(dvi_mon1_t *d, uint32_t base);   /* check ID, display and cursor on, clear screen */
uint32_t dvi_mon1_get_id(const dvi_mon1_t *d);
uint32_t dvi_mon1_status(const dvi_mon1_t *d);
int      dvi_mon1_wait_idle(const dvi_mon1_t *d);       /* 1 when BUSY went low, 0 on timeout */
int      dvi_mon1_clear_overrun(const dvi_mon1_t *d);
int      dvi_mon1_overrun(const dvi_mon1_t *d);         /* 1 when the OVERRUN flag is set */
int      dvi_mon1_video_locked(const dvi_mon1_t *d);    /* 1 when the video PLL is locked */
void     dvi_mon1_wait_vblank(const dvi_mon1_t *d);     /* bounded wait for the next vertical blanking */

/* ---- display control ---- */
int      dvi_mon1_display(const dvi_mon1_t *d, int on);                    /* text on / black screen */
int      dvi_mon1_cursor(const dvi_mon1_t *d, int on, int blink);          /* block cursor on/off, blink */

/* ---- colours (RGB565, see DVI_MON1_* colour names) ---- */
int      dvi_mon1_set_colors(const dvi_mon1_t *d, uint16_t fg, uint16_t bg);   /* character and background colour */
int      dvi_mon1_set_fg(const dvi_mon1_t *d, uint16_t fg);
int      dvi_mon1_set_bg(const dvi_mon1_t *d, uint16_t bg);
uint32_t dvi_mon1_get_colors(const dvi_mon1_t *d);                              /* bg in [31:16], fg in [15:0] */
int      dvi_mon1_set_border(const dvi_mon1_t *d, uint16_t rgb565);             /* border colour of the 70x50 screen (no effect on other sizes) */
uint16_t dvi_mon1_get_border(const dvi_mon1_t *d);

/* ---- cursor ---- */
int      dvi_mon1_clear(const dvi_mon1_t *d);                              /* blank screen, cursor home */
int      dvi_mon1_home(const dvi_mon1_t *d);                               /* cursor to 0,0 */
int      dvi_mon1_set_cursor(const dvi_mon1_t *d, unsigned col, unsigned row);
int      dvi_mon1_get_cursor(const dvi_mon1_t *d, unsigned *col, unsigned *row);
uint32_t dvi_mon1_scroll_top(const dvi_mon1_t *d);

/* ---- text output ---- */
int      dvi_mon1_putc(const dvi_mon1_t *d, char c);
int      dvi_mon1_write(const dvi_mon1_t *d, const char *s, size_t len);   /* any length, 80 per transfer */
int      dvi_mon1_puts(const dvi_mon1_t *d, const char *s);
int      dvi_mon1_newline(const dvi_mon1_t *d);                            /* CR + LF */
int      dvi_mon1_puts_at(const dvi_mon1_t *d, unsigned col, unsigned row, const char *s);
int      dvi_mon1_printf(const dvi_mon1_t *d, const char *fmt, ...);       /* formatted, 128 characters max */
int      dvi_mon1_clear_line(const dvi_mon1_t *d, unsigned row);           /* blank one row (one cell less on the last row), cursor to its start */

#endif /* DVI_MON1_H_ */
