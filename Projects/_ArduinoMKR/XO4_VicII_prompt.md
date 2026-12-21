# XO4 VICII - hardware build prompt

Use this prompt to recreate the VICII companion-chip hardware (design version 0x27, VICVER 0x07)
on the MachXO4 Companion board. It covers only the FPGA design: the custom IPs, the Propel SoC,
the Radiant project, the passive RISC-V firmware, simulation, build and programming. The Arduino
sketches and the XO4Vic MKR library are out of scope (see `doc/Arduino_XOVic_Library.docx`).

Reference documents: `doc/VICII_V27_Spec.docx` (architecture and registers), `doc/VIC_Plan.md`
(original VIC-II plan).

---

## 1. Goal

Build a VIC-II style video controller in the MachXO4 that an Arduino MKR1000 drives over SPI:

- DVI output 640 x 480 at 59.94 Hz (858 x 525 total, 27 MHz pixel clock), TMDS on 4 pseudo-differential pairs.
- 320 x 200 display window (2 x 2 screen pixels, lines 40 to 439) with a border.
- Modes: 4-bit bitmap 320 x 200, 40 x 25 text (8-line font) or 40 x 20 (10-line font), text over bitmap,
  640 x 400 x 1 bit mono.
- 4 CLUTs of 16 x 24-bit RGB, selectable per layer and per sprite.
- 8 sprites 24 x 21 at 4 bpp, expand, priority, collisions, mono mode, relative (scroll-following) mode.
- Hardware scrolling (offset + fine scroll + automatic scroll), wrap-around.
- SPI DMA: the MKR writes and reads all video memory and registers without the CPU.
- Passive RISC-V CPU: releases the MKR reset, sets CPU ready, UART test console.

## 2. Rules for the work

- Every FPGA programming (SRAM or flash) needs explicit user approval for that bitstream.
- The MKR RESET# pin is open drain: drive it low or release it, never drive it high.
- Do not edit installed IP, the IP catalog or toolchain files. Own IP lives in `custom_IP/` and is
  installed to the local IP catalog as `custom_module_<name>_<version>`. Vendor name: `custom`.
- No personal data in files, IP metadata or external requests.
- Follow the lattice-prompt workflow: read the operational advisory and the workflow phase resources;
  `validate_topology` and `validate_timing` must pass before a build is reported complete.
- Discuss a design change before implementing it; implement only on an explicit go.

## 3. Target and tools

| Item | Value |
|---|---|
| Board | MachXO4 Companion board |
| Device | LFMXO4-110HC-6BBG256I (9400 LUT4, 48 EBR) |
| Tools | Lattice Radiant 2026.1.1 (Synplify Pro), Lattice Propel (SoC Builder, SDK) |
| Workspace | `VICII/soc/` (Radiant project `mkr_xo4c.rdf`, Propel design `Soc_HW/Soc_HW.sbx`) |
| Firmware | `VICII/XO4_SW/` (Propel SDK project) |
| Top module | `mkr_xo4c_top` (`VICII/soc/top/mkr_xo4c_top.v`) = `Soc_HW` + 10 CSI LP pads |

## 4. Pins (`VICII/soc/mkr_xo4c.pdc`)

| Port | Ball | I/O standard / notes |
|---|---|---|
| clk_12m_i | T9 | LVCMOS33, 12 MHz board oscillator |
| rstn_i | D10 | LVCMOS33 pull-up, push button SW2 (active low) |
| rx_i / tx_o | B11 / A12 | LVCMOS33, FTDI UART 115200 8N1 |
| led_o[3:0] | G14, E14, G15, G13 | LVCMOS33 drive 8, active high |
| dip_i[1:0] | B16, C15 | LVCMOS33 no pull (board pull-ups); dip_i[0] ON = MKR reset bypass |
| tmds_clk_p_o / n_o | T7 / R8 | LVCMOS33 drive 12 fast, pseudo-differential |
| tmds_d_p_o[0..2] | M6, R7, P8 | same |
| tmds_d_n_o[0..2] | L8, P7, T8 | same |
| csi_lp_i[9:0] | R1, P2, N2, P1, M3, N1, M1, L2, L3, L1 | LVCMOS12, no pull, CLAMP=OFF, `syn_force_pads` (tied to TMDS nets through 49.9 ohm; must stay high-Z) |
| mkr_sck_i | E10 | LVCMOS33 pull-down (MKR D9) |
| mkr_mosi_i | A8 | LVCMOS33 pull-down (MKR D8) |
| mkr_miso_o | F10 | LVCMOS33 drive 8 (MKR D10), high-Z while CS is high |
| mkr_cs_n_i | F8 | LVCMOS33 pull-up (MKR D4) |
| mkr_irq_n_o | B9 | LVCMOS33 drive 8 (MKR D5), active low |
| mkr_rst_n_o | E9 | LVCMOS33 drive 8, OPENDRAIN=ON (MKR RESET) |

Timing constraints: `clk_12m` 83.333 ns; `mkr_sck` 50 ns (20 MHz for margin, MKR runs 12 MHz);
PLL clocks and `mkr_sck` in asynchronous clock groups; false paths on the static I/O (CSI pads, LEDs,
UART, button, DIP, MKR CS/IRQ/RESET/MOSI/MISO).

## 5. Clocks and reset

- `pll_dvi` (PLL 3.0.1): CLKI 12 MHz; CLKOS 27 MHz = system, bus, pixel and RAM clock; CLKOP 135 MHz
  = TMDS serializer clock (5 x, DDR, 270 Mbit/s per lane). The two outputs are related and timed together.
- The SPI SCK domain is the only asynchronous domain; it crosses with toggle + 3-FF synchronisers.
- System reset: `cpu0_inst/system_resetn_o` to mkr_spi and VIC; the RAM resets are tied to 0.
  `vic1_inst/pll_lock_i` from the PLL lock.

## 6. Propel SoC (`Soc_HW`)

| Instance | IP | Notes |
|---|---|---|
| cpu0_inst | RISC-V cpu 1.2.0 | mkr_spi INTR on IRQ_S2 |
| system0_inst | system memory 2.6.0 | 8 KB, holds the firmware |
| ahbl0_inst | AHB-Lite interconnect 1.6.0 | |
| ahbl2apb0_inst | AHB-Lite to APB bridge 1.2.0 | |
| apb0_inst | APB interconnect 1.5.0 | APB_M01 to mkr_spi APB_S0 at 0x10040000 |
| uart0_inst | UART 1.6.0 | 0x10000000, 27 MHz, divisor 234 |
| pll_dvi_inst | PLL 3.0.1 | see section 5 |
| mkr_spi0_inst | custom mkr_spi 1.0.0 | CLK_HZ 27000000, T1_EN 0, HOLD_AT_RESET 1, AUTO_MS 500, DIP_BYPASS_LEVEL 0 |
| vic1_inst | custom vic 2.0.0 | VICVER 7 |
| ram_bm_inst | RAM_DP_True 3.1.0 | 32768 x 8 |
| ram_scr_inst | RAM_DP_True 3.1.0 | 1024 x 8 |
| ram_col_inst | RAM_DP_True 3.1.0 | 1024 x 8 |
| ram_fnt_inst | RAM_DP_True 3.1.0 | 2048 x 8 |
| ram_spr_inst | RAM_DP_True 3.1.0 | 2048 x 8 |

RAM configuration (all five): both ports 8 bit, REGMODE false, WRITE_MODE normal, RESETMODE async,
INIT_MODE none, both clocks on CLKOS. Port A (MEMIF_S0) goes to the VIC (VID_BM, VID_SCR, VID_COL,
VID_FNT, VID_SPR); port B (MEMIF_S1) goes to mkr_spi (MEM_BM, MEM_SCR, MEM_COL, MEM_FNT, MEM_SPR).

Register bus mkr_spi target 0 to VIC: `t0_req_o, t0_we_o, t0_addr_o[15:0], t0_wd_o[7:0], t0_cpu_o`
to the VIC `t_*_i`; `t_ack_o, t_rd_o[7:0]` back; `t0_cons_o, t0_cons_addr_o` (clear-on-read report);
VIC `irq_o` and `vblank_o` to `t0_irq_i`, `t0_vblank_i`. Target 1 inputs tied to 0.

`VICII/soc/Soc_HW_create.tcl` holds the Propel commands that add and connect the custom blocks and RAMs.

## 7. Custom IP 1: mkr_spi 1.0.0 (`custom_IP/mkr_spi/`)

Gateway between the MKR, the CPU (APB slave) and the design. Files: `mkr_spi.v` (top), `mkr_spi_target.v`,
`mkr_spi_dma.v`, `mkr_spi_hub.v`, `mkr_spi_rstctl.v`, plus `metadata.xml`, `bus_interface.xml`,
`memory_map.xml` and a firmware driver.

- **mkr_spi_target** (SCK domain): SPI mode 0, MSB first. MOSI sampled on rising SCK; after 8 bits the byte,
  a first-byte flag and a toggle go to the system side. MISO shifted on falling SCK, loaded with the next
  byte prepared one byte ahead; the first byte returns the status byte. CS high resets the bit counter.
- **mkr_spi_dma**: opcode bit 7 = 0, bits [6:4] target (0 = VIC + system registers, 1 = second block,
  disabled), bits [3:0] function: 0x2 WR8 (op, A8, data... at 0xD000 + A8), 0x3 RD8 (op, A8, dummy,
  data...), 0xA WR16 (op, AH, AL, data...), 0xB RD16 (op, AH, AL, dummy, data...), 0x05 STAT. Auto
  increment, read prefetch one byte ahead, `cons` report when a read byte was really shifted out (VIC
  clears $D01E/$D01F only then). Unknown opcode sets the error bit and is ignored.
- **mkr_spi_hub**: decodes the 16-bit bus for SPI DMA and CPU (APB, one bus byte per 32-bit word:
  CPU address = 0x10040000 + 4 x bus address), routes to the RAM ports B, the VIC register bus, target 1,
  and holds the system registers below.
- **mkr_spi_rstctl**: MKR RESET# control. Holds the MKR in reset after power-up (HOLD_AT_RESET) until the
  CPU writes the control register, or AUTO_MS ms pass. Pulse, bootloader double-tap (two pulses), a
  cool-down so two single pulses never form a double-tap, and DIP bypass.
- Status byte: [7] error, [6] vblank, [5] CPU ready, [4] VIC IRQ, [3] target-1 IRQ. `mkr_irq_n_o` low
  when an enabled interrupt is pending.

System registers (bus 0xD080-0xD0BF):

| Addr | Name | Function |
|---|---|---|
| 80-83 | ID | "XO4C" |
| 84 | VERSION | 0x27 |
| 85 | CAPS | 0xFF: [0] bitmap, [1] text, [2] 640x400 mono, [3] sprites, [4] scroll, [5] 4 CLUTs, [6] relative sprites, [7] fixed text |
| 87 | SCRATCH | R/W |
| 88 | STATUS | status byte |
| 89 / 8A | SYS_IRQ / SYS_IRQ_EN | [2] mailbox from CPU (W1C) |
| 92 | ERR | [2] bad opcode (W1C) |
| 94-97 | MBOX_IN | MKR to CPU; writing 0x97 interrupts the CPU |
| 98-9B | MBOX_OUT | CPU to MKR |
| 9C / 9D | LED / DIP | |
| A0 | CPU_CTRL | CPU only: [0] CPU ready |
| A1 | MKR_RST | CPU only: W [0] hold, [1] pulse, [2] boot; R status |
| A4-A7 / A8-AB / AC-AF | counters | CPU only: SPI write bytes, read bytes, transactions |
| B0 / B1 | CPU_IRQ / CPU_IRQ_EN | CPU only: [0] mailbox in, [1] VIC IRQ |

## 8. Custom IP 2: vic 2.0.0 (`custom_IP/vic/`)

No APB; all register traffic comes over the register bus from mkr_spi. Parameter VICVER = 7.
Files: `vic.v` (top), `vic_regs.v`, `vic_video.v`, `vic_sprite.v`, `vic_tmds.v`.

- **vic_regs**: registers $D000-$D03F, bus side of the CLUTs ($D400-$D4FF), IRQ latch/enable, collision
  latches (clear on read, via `cons` for SPI reads, immediately for CPU reads), frame counter, auto scroll.
  One-clock answer for registers, a few clocks for CLUT reads.
- **vic_video**: 858 x 525 timing at 27 MHz; 4-stage pipeline (address, RAM data, colour index, CLUT to
  RGB888). Bitmap 160 bytes/line (high nibble = left pixel, value 0 = $D021); text 40 x 25 or 40 x 20,
  screen code bit 7 = reverse, colour RAM [3:0] foreground, [7:4] cell background; hires 80 bytes/line,
  bit 7 = left, pixel 0 = $D021, 1 = $D022 (or per 16 x 16 cell from colour RAM). Scroll: once per frame
  after the window, x0 = (OFFSETX - XSCROLL) mod W, y0 = (OFFSETY + 3 - YSCROLL) mod H (W x H = 320 x 200,
  640 x 400 in hires); border, window and sprites stay in screen coordinates. Four CLUTs; CLUTSEL picks
  per layer, SPRCLUTA/B per sprite, CR3 bit 0 inverts bit 0 of every table number. Relative sprites:
  x = (X - 24 - x0) mod 320, y = (Y - 51 - y0) mod 200. Border above all; sprites over graphics or behind
  the foreground (MxDP).
- **vic_sprite**: 8 sprites, 24 x 21, 4 bpp, 12 bytes/line, sprite n at 0x9000 + n x 256; X/Y expand;
  mono mode (non-zero pixels take MxC); collision masks per clock. X 24 / Y 51 = top-left of the window.
- **vic_tmds**: three DVI 1.0 8b/10b encoders (transition minimisation, DC balance, control tokens) and
  the 10:1 serializer (ODDR at 135 MHz), plus the clock lane; outputs as complementary LVCMOS33 pairs.

VIC registers:

| Addr | Name | Function |
|---|---|---|
| D000-D00F | MxX / MxY | sprite positions |
| D010 | MSIGX | sprite X bit 8 |
| D011 | CR1 | [5] BMM, [4] DEN, [3] RSEL, [2:0] YSCROLL (3 = no shift) |
| D012 | RASTER | current source line (R) |
| D013 / D014 / D018 | - | read 0xFF |
| D015 | MxE | sprite enable |
| D016 | CR2 | [3] CSEL, [2:0] XSCROLL; reads {11, [5:0]} |
| D017 | MxYE | Y expand |
| D019 | IRQ | [1] MBC, [2] MMC, [3] VBL, [7] IRQ; W1C; reads {irq, 111, latch} |
| D01A | IRQEN | enables [3:0]; reads {F, [3:0]} |
| D01B | MxDP | behind foreground |
| D01C | MxMC | mono mode |
| D01D | MxXE | X expand |
| D01E / D01F | MxM / MxD | collisions, clear on read |
| D020 / D021 / D022 | EC / B0C / B1C | border, background, hires pixel-1 colour |
| D023-D026 | - | stored only |
| D027-D02E | MxC | sprite colour (4 bits; upper nibble reads F) |
| D02F | CR3 | [0] CLUT swap, [1] text over bitmap, [2] 10-line font, [3] cell background, [4] 640x400 mono, [5] text fixed |
| D030 | FRAME | frame counter (R) |
| D031 / D032 | OFFSETXL / XH | 10-bit X offset |
| D033 / D034 | OFFSETYL / YH | 9-bit Y offset |
| D035 / D036 | AUTOSCROLLX / Y | [3] direction, [2:0] speed: 0 off, 1-3 = 1 px per 8/4/2 frames, 4-7 = 1/2/4/8 px per frame |
| D037 | CLUTSEL | [1:0] graphics, [3:2] text, [5:4] border |
| D038 / D039 | SPRCLUTA / B | 2 bits per sprite, reset 0x55 |
| D03A | SPRREL | relative sprites |
| D03B-D03E | - | read 0xFF |
| D03F | VICVER | 0x07 |

## 9. Bus map (SPI and CPU)

| Address | Contents |
|---|---|
| 0x0000-0x7FFF | bitmap (ram_bm) |
| 0x8000-0x83FF | screen RAM (ram_scr) |
| 0x8800-0x8FFF | font, 16 bytes per character slot (ram_fnt) |
| 0x9000-0x97FF | sprites (ram_spr) |
| 0xD000-0xD03F | VIC registers |
| 0xD080-0xD0BF | system registers |
| 0xD400 / D440 / D480 / D4C0 | CLUT0-3, 16 entries x (R, G, B, -) |
| 0xD800-0xDBFF | colour RAM (ram_col) |

## 10. Firmware FW 2.4 (`VICII/XO4_SW/src/main.c`)

- Lean C for the 8 KB system memory: no C library, no BSP drivers, direct register access.
- At start-up: release the MKR reset, set CPU ready (CPU_CTRL bit 0), print the status on the UART.
  It does not touch the VIC registers or memories and executes no MKR commands.
- UART console (test only): r / b / h MKR reset pulse / bootloader / hold, s status, p / k / x / n bitmap
  tests, v CLUT swap, w / q bus write / read, t / g / o / f / c modes, d font + demo text, m 640 x 400
  test, a sprite demo, ? help.
- The image must fit in 8192 bytes (FW 2.4 uses 8168); convert with bin2mem and apply it as the
  system0 memory initialisation, then check that the init was applied in the build.

## 11. Verification and build flow

1. **Simulation**: `custom_IP/sim_sys/` system testbench (`tb_sys.v`, `vic_sys.v`) with Questa; it writes
   frames as PPM pictures for text, 10-line text, bitmap, overlay, hires, scroll (offset, fine, auto),
   CLUTs, sprites, relative sprites and fixed text. Check each picture before building.
2. **Propel**: generate `Soc_HW`; run DRC; `validate_topology` must pass.
3. **Radiant**: build `mkr_xo4c.rdf` (Synplify Pro, Strategy1); `validate_timing` must pass with no
   negative slack on the 27 / 135 MHz clocks and the SCK domain.
4. **Resources** (reference for 0x27): LUT4 about 5921 of 9400, EBR 47 of 48, firmware 8168 of 8192 bytes.
5. **Programming** (only with user approval): SRAM with `VICII/soc/program/program_sram.xcf` first; then
   flash with `program_flash.tck5.xcf` (TCK delay 5). Update the JedecChecksum in the xcf files for a new
   bitstream. The programming tool may report "failed"; the real result is in
   `%APPDATA%\LatticeSemi\DiamondNG\programmer.log` ("Operation: successful").
6. **Bring-up checks**: UART shows FW 2.4 and CPU ready; over SPI the ID reads "XO4C", VERSION 0x27,
   CAPS 0xFF, VICVER 0x07; SCRATCH write/read; DVI picture on the monitor in text, bitmap and hires modes.

## 12. Acceptance

- All simulation pictures correct; topology and timing gates pass; resources fit.
- Programmed to flash, it starts after power-up with the MKR released and the ID / version registers correct.
- The existing MKR sketches (XO4Vic library) run unchanged on the new bitstream.
