# XO4 VICII - hardware build prompt

Use this prompt to recreate the VICII companion-chip hardware (design version 0x2B, VICVER 0x07,
CAPS 0xFB) on the MachXO4 Companion board. It covers only the FPGA design: the custom IPs, the Propel
SoC, the Radiant project, the cpu6510 firmware, simulation, build and programming. The Arduino sketches
and the MKR drivers XO4Vic / XO4Sid are out of scope (see `doc/Arduino_XO4VicII_Library.docx`).

Reference documents: `doc/VICII_V2B_Spec.docx` (architecture, registers, pins), `doc/VIC_Plan.md`,
`doc/SID_Plan.md`, the IP pages `custom_IP/*/doc/introduction.html`. The 0x27 version of this prompt
(RISC-V, DVI) is history; `doc/VICII_V27_Spec.docx` describes that design.

---

## 1. Goal

Build a VIC-II style video controller with a SID 6581 sound block in the MachXO4 that an Arduino MKR1000
drives over SPI:

- HDMI output, CEA-861 720 x 480p at 59.94 Hz (858 x 525 total, 27 MHz pixel clock): 640-clock picture
  with 40 border pixels left and right, TMDS on 4 pseudo-differential pairs.
- HDMI audio: 48 kHz 2-channel L-PCM in data islands (ACR N 6144 / CTS 27000, AVI and Audio InfoFrames).
- 320 x 200 display window (2 x 2 screen pixels) with a border.
- Modes: 4-bit bitmap 320 x 200, 40 x 25 text (8-line font) or 40 x 20 (10-line font), text over bitmap.
  The 640 x 400 mono mode is removed (VIC parameter HIRES_EN = 0, CAPS bit 2 = 0).
- 4 CLUTs of 16 x 24-bit RGB, selectable per layer and per sprite.
- 8 sprites 24 x 21 at 4 bpp, expand, priority, collisions, mono mode, relative (scroll-following) mode.
- Hardware scrolling (offset + fine scroll + automatic scroll), wrap-around.
- SID 6581 sound on SPI target 1, PWM audio on ball E16 (PMOD) with silence fade, and a 48 kHz sample
  stream to the VIC for HDMI audio.
- sidplayer: 8 play slots that play stored sound sequences (SIDLoops) from a 4 KB loop RAM.
- SPI DMA: the MKR writes and reads all video memory, registers and sound blocks without the CPU.
- cpu6510 (6510-compatible) with uart6526: boot screen, MKR reset release, CPU ready, UART console.
- The VIC writes the boot screen again after every reset (also the SW2 button, which does not reload
  the FPGA).
- Program ID (JTAG USERCODE) 0xB19B00B5.

## 2. Rules for the work

- Every FPGA programming (SRAM or flash) needs explicit user approval for that bitstream.
- The MKR RESET# pin is open drain: drive it low or release it, never drive it high.
- Do not edit installed IP, the IP catalog or toolchain files. Own IP lives in `custom_IP/` and is
  installed to the local IP catalog as `custom_module_<name>_<version>`. Vendor name: `custom`.
- No personal data in files, IP metadata or external requests.
- Follow the lattice-prompt workflow: read the operational advisory and the workflow phase resources;
  `validate_topology` and `validate_timing` must pass before a build is reported complete.
- Only one Questa simulation at a time (single licence).
- Discuss a design change before implementing it; implement only on an explicit go.
- The MKR sets all VIC and SID registers itself; the hardware and firmware make no assumptions for it.

## 3. Target and tools

| Item | Value |
|---|---|
| Board | MachXO4 Companion board |
| Device | LFMXO4-110HC-6BBG256I (9400 LUT4, 4700 SLICE, 48 EBR) |
| Tools | Lattice Radiant 2026.1.1 (Synplify Pro in area mode: strategy `PROP_SYN_EdfArea = True`, Questa), Lattice Propel (SoC Builder), Python 3 |
| Workspace | `VICII/soc/` (Radiant project `mkr_xo4c.rdf`, Propel design `Soc_HW/Soc_HW.sbx`) |
| Firmware | `custom_IP/cpu6510/fw/fw6510.asm` (6510 assembler), image `fw6510.mem` |
| Top module | `mkr_xo4c_top` (`VICII/soc/top/mkr_xo4c_top.v`) = `Soc_HW` + 10 CSI LP pads |

## 4. Pins (`VICII/soc/mkr_xo4c.pdc`)

| Port | Ball | I/O standard / notes |
|---|---|---|
| clk_12m_i | T9 | LVCMOS33, 12 MHz board oscillator |
| rstn_i | D10 | LVCMOS33 pull-up, push button SW2 (active low) |
| rx_i / tx_o | B11 / A12 | LVCMOS33 (rx pull-up, tx drive 8), FTDI UART 115200 8N1 |
| audio_o | E16 | LVCMOS33 drive 8, no pull; PMOD_4 (top row "PIN 3") to an amplified speaker |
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

35 PIO plus 4 JTAG. Timing constraints: `clk_12m` 83.333 ns; `mkr_sck` 50 ns (20 MHz for margin, MKR runs
12 MHz); PLL clocks and `mkr_sck` in asynchronous clock groups; false paths on the static I/O (CSI pads,
LEDs, UART, audio, button, DIP, MKR CS/IRQ/RESET/MOSI/MISO).

## 5. Clocks and reset

- `pll_dvi`: CLKI 12 MHz; CLKOS 27 MHz = system, bus, pixel, CPU, SID and RAM clock; CLKOP 135 MHz = TMDS
  serializer clock (5 x, DDR, 270 Mbit/s per lane). The two outputs are related and timed together.
- The SPI SCK domain is the only asynchronous domain; it crosses with toggle + 3-FF synchronisers.
- Reset: `rst_and_0` (board button and PLL lock) to `cpu65100_inst/rst_n_i`; the PLL lock also to
  `cpu65100_inst/pll_lock_i` and `vic1_inst/pll_lock_i`. `cpu65100_inst/sys_rst_n_o` (high 16 clocks after
  lock) resets mkr_spi, VIC, uart6526, sid6581 and sidplayer. The RAM resets are tied to 0.

## 6. Propel SoC (`Soc_HW`)

| Instance | IP | Notes |
|---|---|---|
| cpu65100_inst | custom cpu6510 1.0.0 | INIT_FILE = absolute path of `custom_IP/cpu6510/fw/fw6510.mem`; APB_M0 to mkr_spi APB_S0 (offset 0); mkr_spi INTR to IRQ_S0; port_i tied to 0xFF |
| uart65260_inst | custom uart6526 1.0.0 | CLK_HZ 27000000, BAUD 115200; on the cpu6510 I/O bus (io_*), irq_o to io_irq_i; rx_i / tx_o to the pins |
| pll_dvi_inst | PLL | see section 5 |
| mkr_spi0_inst | custom mkr_spi 1.0.0 | CLK_HZ 27000000, T1_EN 1, HOLD_AT_RESET 1, AUTO_MS 500, DIP_BYPASS_LEVEL 0; hub VERSION 0x2B, CAPS 0xFB (set in `mkr_spi.v`) |
| vic1_inst | custom vic 2.0.0 (RTL 2.1) | VICVER 7, HDMI 1, HIRES_EN 0; BOOT_ROM = absolute path of `VICII/soc/init/boot_rom.mem` |
| sid0_inst | custom sid6581 1.0.0 | CLK_HZ 27000000, SID_HZ 985248; FADE 1 (defaults); audio_o to the pin; sample_o / sample_stb_o to VIC aud_i / aud_stb_i |
| sidplayer0_inst | custom sidplayer 1.0.0 | CLK_HZ 27000000, TICK_US 16714; s_* to mkr_spi t1_*, m_* to sid0 |
| ram_bm_inst | RAM_DP_True 3.1.0 | 32768 x 8, no init |
| ram_scr_inst | RAM_DP_True 3.1.0 | 1024 x 8, INIT_FILE `VICII/soc/init/boot_scr.mem` |
| ram_col_inst | RAM_DP_True 3.1.0 | 1024 x 8, INIT_FILE `VICII/soc/init/boot_col.mem` |
| ram_fnt_inst | RAM_DP_True 3.1.0 | 2048 x 8, INIT_FILE `VICII/soc/init/boot_fnt.mem` |
| ram_spr_inst | RAM_DP_True 3.1.0 | 2048 x 8, no init |

RAM configuration (all five): both ports 8 bit, REGMODE false, WRITE_MODE normal, RESETMODE async, both
clocks on CLKOS; the three boot RAMs use INIT_MODE mem_file, INIT_FILE_FORMAT hex (absolute paths with
forward slashes). Port A (MEMIF_S0) goes to the VIC (VID_BM, VID_SCR, VID_COL, VID_FNT, VID_SPR); port B
(MEMIF_S1) goes to mkr_spi (MEM_BM, MEM_SCR, MEM_COL, MEM_FNT, MEM_SPR).

Register bus mkr_spi target 0 to VIC: `t0_req_o, t0_we_o, t0_addr_o[15:0], t0_wd_o[7:0], t0_cpu_o` to the
VIC `t_*_i`; `t_ack_o, t_rd_o[7:0]` back; `t0_cons_o, t0_cons_addr_o` (clear-on-read report); VIC `irq_o`
and `vblank_o` to `t0_irq_i`, `t0_vblank_i`.

Target 1: mkr_spi `t1_req_o, t1_we_o, t1_addr_o, t1_wd_o, t1_cpu_o` to sidplayer `s_req_i, s_we_i,
s_addr_i, s_wd_i, s_cpu_i`; `s_ack_o, s_rd_o` to `t1_ack_i, t1_rd_i`; `s_irq_o` to `t1_irq_i`. sidplayer
`m_req_o, m_we_o, m_addr_o, m_wd_o, m_cpu_o` to sid6581 `req_i, we_i, addr_i, wd_i, cpu_i`; sid6581
`ack_o, rd_o` to `m_ack_i, m_rd_i`; sid6581 `irq_o` unused (always 0).

`VICII/soc/Soc_HW_create.tcl` holds the recorded Propel commands of the last session.

## 7. Custom IP 1: mkr_spi 1.0.0 (`custom_IP/mkr_spi/`)

Gateway between the MKR, the CPU (APB target) and the design. Files: `mkr_spi.v` (top), `mkr_spi_target.v`,
`mkr_spi_dma.v`, `mkr_spi_hub.v`, `mkr_spi_rstctl.v`, plus `metadata.xml`, `bus_interface.xml`,
`memory_map.xml`.

- **mkr_spi_target** (SCK domain): SPI mode 0, MSB first. MOSI sampled on rising SCK; after 8 bits the byte,
  a first-byte flag and a toggle go to the system side. MISO shifted on falling SCK, loaded with the next
  byte prepared one byte ahead; the first byte returns the status byte. CS high resets the bit counter.
- **mkr_spi_dma**: opcode bit 7 = 0, bits [6:4] target (0 = VIC + system registers, 1 = sound), bits [3:0]
  function: 0x2 WR8 (op, A8, data... at 0xD000 + A8), 0x3 RD8 (op, A8, dummy, data...), 0xA WR16 (op, AH,
  AL, data...), 0xB RD16 (op, AH, AL, dummy, data...), 0x05 STAT. Target 1: 0x12, 0x13, 0x1A, 0x1B. Auto
  increment, read prefetch one byte ahead, `cons` report when a read byte was really shifted out (VIC
  clears $D01E/$D01F only then). Unknown opcode sets the error bit and is ignored.
- **mkr_spi_hub**: decodes the 16-bit bus for SPI DMA and CPU (APB, one bus byte per 32-bit word: PADDR =
  4 x bus address), routes target 0 to the RAM ports B, the VIC register bus and the system registers, and
  target 1 to the t1 bus (full 16-bit address).
- **mkr_spi_rstctl**: MKR RESET# control. Holds the MKR in reset after power-up (HOLD_AT_RESET) until the
  CPU writes the control register, or AUTO_MS ms pass. 10 ms pulse, bootloader double-tap (two pulses
  100 ms apart), a 1 s cool-down so two single pulses never form a double-tap, and DIP bypass.
- Status byte: [7] error, [6] vblank, [5] CPU ready, [4] VIC IRQ, [3] target-1 IRQ. `mkr_irq_n_o` low when
  the VIC IRQ, the target-1 IRQ or an enabled mailbox event is pending.

System registers (bus 0xD080-0xD0BF):

| Addr | Name | Function |
|---|---|---|
| 80-83 | ID | "XO4C" |
| 84 | VERSION | 0x2B |
| 85 | CAPS | 0xFB: [0] bitmap, [1] text, [2] 640x400 mono = 0, [3] sprites, [4] scroll, [5] 4 CLUTs, [6] relative sprites, [7] fixed text |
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

## 8. Custom IP 2: vic 2.0.0, RTL 2.1 (`custom_IP/vic/`)

No APB; all register traffic comes over the register bus from mkr_spi. Parameters VICVER = 7, HDMI = 1,
HIRES_EN = 0. Files: `vic.v` (top), `vic_regs.v`, `vic_video.v`, `vic_sprite.v`, `vic_tmds.v`, `vic_hdmi.v`.

- **vic_regs**: registers $D000-$D03F, bus side of the CLUTs ($D400-$D4FF), IRQ latch/enable, collision
  latches (clear on read, via `cons` for SPI reads, immediately for CPU reads), frame counter, auto scroll.
- **vic_video**: CEA 720 x 480p timing (858 x 525 at 27 MHz, HSYNC 62 clocks, VSYNC 6 lines, both
  negative; 640-clock picture with 40 border pixels each side). 4-stage pipeline (address, RAM data, colour
  index, CLUT to RGB888). Bitmap 160 bytes/line (value 0 = $D021); text 40 x 25 or 40 x 20, screen code
  bit 7 = reverse, colour RAM [3:0] foreground, [7:4] cell background. Scroll once per frame after the
  window: x0 = (OFFSETX - XSCROLL) mod 320, y0 = (OFFSETY + 3 - YSCROLL) mod 200. Four CLUTs; CLUTSEL per
  layer, SPRCLUTA/B per sprite, CR3 bit 0 inverts bit 0 of every table number. Relative sprites:
  x = (X - 24 - x0) mod 320, y = (Y - 51 - y0) mod 200. Border above all; sprites over graphics or behind
  the foreground (MxDP). With HIRES_EN = 0 the hires path is tied off ($D02F bit 4 stored, no effect).
- **vic_sprite**: 8 sprites, 24 x 21, 4 bpp, 12 bytes/line, sprite n at 0x9000 + n x 256; X/Y expand;
  mono mode (non-zero pixels take MxC); collision masks per clock. X 24 / Y 51 = top-left of the window.
  Measured on the board: a sprite at X = 24 + x shows 1 pixel left of bitmap column x; sketches that line
  sprites up with the bitmap use X = 25 + x (vic_sprite.v is unchanged).
- **Boot screen restore** (`vic.v`): after every reset a sequencer writes the screen and colour RAM through
  port A (1024 clocks) from a 1024 x 9 ROM `brom` filled by `$readmemh(BOOT_ROM)`: bits [7:0] screen code,
  bit 8 = 1 gives colour $08, else $0B. Only the `$readmemh` array maps into an EBR (a case table or ROM
  in logic does not fit). After changing the VIC RTL, force the Propel regeneration with
  `propel_config_ip` on vic1_inst with empty parameters; a generate alone does not pick it up.
- **vic_hdmi / vic_tmds**: three 8b/10b encoders and the 10:1 serializers (ODDRXE at 135 MHz) plus the
  clock lane. With HDMI = 1, one data island per line in the horizontal blanking: an audio sample packet
  (up to 4 samples from aud_i / aud_stb_i, mono on left and right) and, in turn, ACR (N 6144, CTS 27000),
  AVI InfoFrame (RGB, 4:3, VIC 2) and Audio InfoFrame (2 channels); preambles, guard bands, TERC4 and BCH
  per HDMI 1.4.

VIC registers: as in `doc/VICII_V2B_Spec.docx` section 4.1 (unchanged from 0x27 except that $D022 and
$D02F bit 4 have no effect with HIRES_EN = 0). $D03F VICVER = 0x07.

## 9. Custom IP 3 and 4: sid6581 1.0.0 and sidplayer 1.0.0

- **sid6581** (`custom_IP/sid6581/`): 3 voices (24-bit oscillator, triangle / sawtooth / pulse / noise,
  ANDed combinations, ADSR with the 6581 rate table, exponential decay and the ADSR delay bug, sync, ring),
  state-variable filter (LP/BP/HP, non-linear 6581 cutoff table in one EBR, 16 resonance steps, 3OFF),
  volume with the 6581 DC offset, C64 output stage (about 16 kHz low-pass, 16 Hz high-pass). A 19-step
  sequencer per SID clock computes everything with one shared multiplier. Outputs: sample_o at exactly
  48 kHz with sample_stb_o, and audio_o PWM (512 clocks per period, 52.7 kHz, 9-bit duty with noise
  shaping, silence = exact 50 %; FADE: after 100 ms of silence ramp to 0 % in 0.3 s, back up in 10 ms).
  Registers $00-$1F as the 6581 (only address bits [4:0] decoded; write-only registers read $FF).
- **sidplayer** (`custom_IP/sidplayer/`): between mkr_spi target 1 and the sid6581; passes every SID
  access through. 4 KB loop RAM (4 EBR) at $0000-$0FFF, empty after configuration; directory of 16
  entries (start, loop; start 0 = empty, loop $FFFF = play once). Stream: $00-$18 reg, value; $80+n end
  of frame + n frames wait; $7E loop; $7F end. 8 slots served in order every frame; START write
  ($D028+slot: [3:0] entry, [5:4] voice, voice remap of the voice-1 registers). Registers $D020 STATUS,
  $D021 END, $D022 IEN, $D023 CTRL ([0] on, [1] voice lock, [2] drop $15-$18), $D024/25 TICK (us),
  $D026 VERSION 0x10. Safety stop after 255 bytes in one frame. s_irq_o = END & IEN.
- PC tools: `mkr/scripts/sid2loop.py`, `mid2loop.py`, `sidloop_pack.py` (loop sets),
  `sidplayer_ref.py` (reference model); `custom_IP/sid6581/tools/mk_fc_rom.py` (cutoff table).

## 10. Custom IP 5 and 6: cpu6510 1.0.0 and uart6526 1.0.0

- **cpu6510** (`custom_IP/cpu6510/`): 6502 core with all 151 documented opcodes, NMOS decimal mode, IRQ
  (level), NMI (edge), BRK; undocumented opcodes are NOPs; one core cycle every second clock (13.5 MHz).
  2 KB memory in EBR from INIT_FILE. CPU map: $0000/$0001 I/O port, $0002-$07FF memory, $D000-$DFFF APB
  window (PADDR = {address, 2'b00}, waits for PREADY), $E000-$E0FF I/O bus, $F800-$FFFF the same 2 KB again
  (code and vectors); other addresses read $FF. $0200-$07FF is the same memory as $FA00-$FFFF.
- **uart6526** (`custom_IP/uart6526/`): UART 8N1 with the 6526 CIA register layout at $E000 (16 registers
  repeated): $4/$5 TA = clocks per bit (234 at 27 MHz = 115200), $C SDR send / receive, $D ICR (SP =
  byte received, TA = byte sent, masks, read clears), $E CRA bit 0 = transmitter busy; other registers 0.

## 11. Firmware fw6510 1.1 (`custom_IP/cpu6510/fw/fw6510.asm`)

- Assemble: `python -I custom_IP/cpu6510/tools/asm6502.py fw6510.asm -o fw6510.mem -l fw6510.lst`
  (2048 lines, one hex byte per line). cpu6510 INIT_FILE points at this file; rebuild the bitstream after a
  firmware change.
- Memory: zero page $02-$3F for variables, stack at $0100, code from $FA00, vectors at $FFFA.
- At start-up: boot colours into CLUT3 entries 8-11 (keep in step with `boot_screen.py`), text mode on,
  show the boot screen for 30 frames (0.5 s), then release the MKR reset, set CPU ready (CPU_CTRL bit 0)
  and print the status on the UART. After that it does not touch the VIC registers or memories and
  executes no MKR commands.
- UART console: r MKR reset pulse, b bootloader, h hold / release, s status, ? help, w AAAA DD write a
  byte, q AAAA read a byte.

## 12. Boot screen RAM init

- `custom_IP/vic/tools/boot_screen.py` writes `VICII/soc/init/boot_scr.mem`, `boot_col.mem`, `boot_fnt.mem`
  and `boot_rom.mem`: "** XO4 COMPANION Vxx **" (xx = design version) and "VICII 6569  SID 6581".
  `boot_preview.py` (same folder) draws `boot_preview.png` from them.
- Regenerate it when the design version changes, then rebuild; the RAM init files are applied by Propel
  (INIT_MODE mem_file). Check in the build that the init was applied.
- `VICII/soc/init/boot_rom.mem` (1024 lines, 3 hex digits) is the VIC copy of the same text for the restore
  after reset: [7:0] from `boot_scr.mem`, bit 8 = 1 where `boot_col.mem` holds $08. It is synthesised
  into the VIC (not a Propel RAM init), so the rebuild after a version change picks it up too.

## 13. Verification and build flow

1. **Simulation** (Questa, one at a time):
   - `custom_IP/vic/sim/tb_hdmi.v`: HDMI data islands, checked with `custom_IP/vic/tools/hdmi_check.py`.
   - `custom_IP/sid6581/sim/tb_sid6581.v` and `tb_sid_idle.v` (silence, fade, no idle tones);
     `samples2wav.py` / `idle_tone.py` in `custom_IP/sid6581/tools/` for listening and analysis.
   - `custom_IP/sidplayer/sim/tb_sidplayer.v` against `sidplayer_ref.py`.
   - `custom_IP/cpu6510/sim/run_sim.ps1`: instruction test traced against `sim6502.py`, then fw6510 over the UART.
2. **Propel**: generate `Soc_HW`; run DRC; `validate_topology` must pass.
3. **Radiant**: build `mkr_xo4c.rdf` (Synplify Pro); `validate_timing` must pass with no negative slack on
   the 27 / 135 MHz clocks and the SCK domain.
4. **Resources** (reference for 0x2B, JED 0xABAB): SLICE 4665 of 4700 (99 %), LUT4 9246 of 9400, EBR 46
   of 48 (bitmap 32, screen 1, colour 1, font 2, sprites 2, VIC boot ROM 1, cpu 2, sid 1, sidplayer 4),
   PIO 35 + 4 JTAG. The logic is nearly full: removing the hires mode was needed to fit the sidplayer, and
   the boot screen restore needed Synplify area mode. Next savings if needed: synthesis target frequency
   200 MHz down to about 40 MHz, retiming off.
5. **USERCODE**: copy `VICII/soc/impl_1/mkr_xo4c_impl_1.jed` to `VICII/soc/program/mkr_xo4c_impl_1_uc.jed`
   with the line `UH00000000*` replaced by `UHB19B00B5*` (nothing else changes; the JedecChecksum is not
   affected). Do not use `ldc_set_usercode` in the .pdc (not accepted) and do not use `ddtcmd` to patch the
   JED (it zeroes the feature row for this device).
6. **Programming** (only with user approval): SRAM with `VICII/soc/program/program_sram.xcf` first; then
   flash with `program_flash.tck5.xcf` (TCK delay 5); the flash xcf files point at the `_uc.jed`. Update
   the JedecChecksum in the xcf files for a new bitstream (0xABAB for the current 0x2B build). The
   programming tool may report "failed"; the real result is in
   `%APPDATA%\LatticeSemi\DiamondNG\programmer.log` ("Operation: successful").
7. **Bring-up checks**: boot screen on the HDMI monitor for 0.5 s; UART shows fw6510 1.1 and CPU ready; over
   SPI the ID reads "XO4C", VERSION 0x2B, CAPS 0xFB, VICVER 0x07, sidplayer VERSION 0x10; SCRATCH
   write/read; picture in text and bitmap modes; sound on the HDMI monitor and on the PMOD speaker; after
   the SW2 button the clean boot screen comes back.
8. **Clean-up** (optional): `VICII/scripts/clean_soc.tcl` through the Radiant Tcl shell removes the impl_1
   results (`prj_clean_impl`), old build logs, programming job folders and unused IP versions. Run it with
   `CLEAN_MODE=list` first, then `CLEAN_MODE=apply` (permanent). It keeps the project, the sources, the IP
   in use and `program/*_uc.jed`.

## 14. Acceptance

- All simulations pass; topology and timing gates pass; resources fit.
- Programmed to flash with USERCODE 0xB19B00B5, it starts after power-up with the boot screen, the MKR
  released and the ID / version registers correct.
- The MKR sketches (XO4Vic and XO4Sid drivers: VIC_Text, VIC_Font, VIC_Graphics, VIC_Sprites, SID_Play,
  SID_Loops, RAMio_Game, VIC_Animation) run on the new bitstream.
