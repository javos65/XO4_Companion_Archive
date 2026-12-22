/*
 * vic.c - BSP driver for the VIC IP, see vic.h
 */
#include "vic.h"

static inline volatile uint32_t *vic_p(vic_t *v, uint16_t a)
{
    return (volatile uint32_t *)(v->base + ((uint32_t)a << 2));
}

uint8_t vic_init(vic_t *v, uint32_t base)
{
    if (v == NULL) return 0;
    v->base = base ? base : VIC_DEFAULT_BASE;
    /* check the ID "XO4C" */
    return (vic_rd(v, VIC_SYS(0)) == 'X') && (vic_rd(v, VIC_SYS(3)) == 'C');
}

uint8_t vic_rd(vic_t *v, uint16_t a)
{
    return (uint8_t)(*vic_p(v, a) & 0xFFu);
}

void vic_wr(vic_t *v, uint16_t a, uint8_t d)
{
    *vic_p(v, a) = d;
}

uint32_t vic_rd32(vic_t *v, uint16_t a)
{
    uint32_t r = 0;
    for (int i = 3; i >= 0; i--) r = (r << 8) | vic_rd(v, (uint16_t)(a + i));
    return r;
}

void vic_fill(vic_t *v, uint16_t a, uint8_t d, uint32_t n)
{
    volatile uint32_t *p = vic_p(v, a);
    while (n--) *p++ = d;
}
