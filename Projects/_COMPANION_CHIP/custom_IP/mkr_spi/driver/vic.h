/*
 * vic.h - BSP driver for the VIC IP (VIC-II style video controller with SPI DMA)
 *
 * The APB window maps the VIC 16-bit bus with one byte per 32-bit word:
 * CPU address = base + 4 x bus address, data in bits [7:0].
 *   0x0000-0x7FFF  bitmap, 320 x 200 x 4 bit, 160 bytes per line, high nibble left
 *   0xD000-0xD03F  VIC registers (VIC-II layout, see doc/VIC_Plan.md)
 *   0xD080-0xD0BF  system registers (ID, mailboxes, LEDs, DIP, MKR reset, counters)
 *   0xD400-0xD47F  CLUT0 / CLUT1, 16 entries x (R, G, B, unused)
 *
 * Return convention: 1 = success, 0 = failure.
 */
#ifndef VIC_H_
#define VIC_H_

#include <stdint.h>
#include <stddef.h>

#include "sys_platform.h"
#if defined(VIC_INST_BASE_ADDR)
#define VIC_DEFAULT_BASE  VIC_INST_BASE_ADDR
#elif defined(VIC0_INST_BASE_ADDR)
#define VIC_DEFAULT_BASE  VIC0_INST_BASE_ADDR
#elif defined(VIC_0_INST_BASE_ADDR)
#define VIC_DEFAULT_BASE  VIC_0_INST_BASE_ADDR
#else
#define VIC_DEFAULT_BASE  0x10040000u
#endif

/* bus addresses */
#define VIC_BITMAP        0x0000u
#define VIC_SCREEN        0x8000u /* 40 x 25 character codes, bit 7 = reverse video */
#define VIC_FONT          0x8800u /* 128 characters x 16-byte slot, bit 7 = left pixel */
#define VIC_COLRAM        0xD800u /* [3:0] foreground, [7:4] cell background */
#define VIC_SPRITES       0x9000u /* sprite n at + n x 256: 21 lines x 12 bytes, high nibble = left pixel */
#define VIC_REG(n)        (0xD000u + (n))
#define VIC_SYS(n)        (0xD080u + (n))
#define VIC_CLUT(t, e, c) (0xD400u + ((t) << 6) + ((e) << 2) + (c))

/* VIC registers (offset from 0xD000) */
#define VIC_CR1           0x11u   /* [5] BMM [4] DEN [3] RSEL */
#define VIC_RASTER        0x12u
#define VIC_SPR_EN        0x15u
#define VIC_CR2           0x16u   /* [3] CSEL */
#define VIC_IRQ           0x19u   /* [3] VBL [2] MMC [1] MBC, write 1 to clear */
#define VIC_IRQ_EN        0x1Au
#define VIC_EC            0x20u
#define VIC_B0C           0x21u
#define VIC_CR3           0x2Fu   /* [0] CLUT swap [1] text over bitmap [2] 10-line font [3] cell bg [4] 640x400 mono */
#define VIC_FRAME         0x30u
#define VIC_VER           0x3Fu

/* system registers (offset from 0xD080) */
#define VIC_SYS_ID        0x00u   /* "XO4C" at 0x00..0x03 */
#define VIC_SYS_VERSION   0x04u
#define VIC_SYS_STATUS    0x08u
#define VIC_SYS_ERR       0x12u
#define VIC_SYS_MBOX_IN   0x14u
#define VIC_SYS_MBOX_OUT  0x18u
#define VIC_SYS_LED       0x1Cu
#define VIC_SYS_DIP       0x1Du
#define VIC_SYS_CPU_CTRL  0x20u   /* [0] CPU ready */
#define VIC_SYS_MKR_RST   0x21u   /* W: [0] hold [1] pulse [2] bootloader; R: status */
#define VIC_SYS_CNT_WR    0x24u
#define VIC_SYS_CNT_RD    0x28u
#define VIC_SYS_CNT_TRANS 0x2Cu
#define VIC_SYS_CPU_IRQ   0x30u   /* [0] mailbox in (W1C) [1] VIC IRQ */
#define VIC_SYS_CPU_IRQEN 0x31u

#define VIC_RST_HOLD      0x01u
#define VIC_RST_PULSE     0x02u
#define VIC_RST_BOOT      0x04u

struct vic_instance {
    uint32_t base;
};
typedef struct vic_instance vic_t;

uint8_t  vic_init(vic_t *v, uint32_t base);
uint8_t  vic_rd(vic_t *v, uint16_t a);
void     vic_wr(vic_t *v, uint16_t a, uint8_t d);
uint32_t vic_rd32(vic_t *v, uint16_t a);           /* 4 bytes, little endian */
void     vic_fill(vic_t *v, uint16_t a, uint8_t d, uint32_t n);

#endif /* VIC_H_ */
