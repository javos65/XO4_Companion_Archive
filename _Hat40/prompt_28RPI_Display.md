# Prompt: DPI666 LCD driver with a bouncing logo on the MachXO4 Companion Board

This prompt rebuilds the MachXO4C_28RPI project: an RTL-only Lattice Radiant design that drives
a Waveshare 2.8" DPI LCD from the MachXO4 Companion Board and shows a logo bouncing around a
black screen. It has two parts under one top level: a reusable LCD driver block with an
AXI4-Stream video input, and a test block that streams the bouncing logo.

## 0. Ground rules

- **Toolchain:** Lattice Radiant 2026.1.1 only. This is a Radiant RTL project, not a Propel design.
  Do not use Propel tools, PropelIPLocal or IP packaging. All blocks are plain RTL in the project.
- **Working directory:** `C:\lscc\workspace\MachXO4C_28RPI`.
- **Device:** LFMXO4-110HC-6BBG256I (MachXO4, 3.3 V core, speed grade 6, industrial) on the
  MachXO4 Companion Board Rev A.
- **Board and pin data:** use only the files in `doc/`:
  - `28RPI_Pinout.xlsx`, Table 1: LCD pin to FPGA ball mapping (authoritative pinout);
  - `XO4_Companion_Mapping.xlsx`: board clock, push buttons, LEDs;
  - `WS_RPI28_LCD.md`: background on the panel. **Its 32 MHz timing and its clock-edge statement
    are not the working settings**; use section 2 of this prompt instead.
- **Reports:** every report is a Word document (`.docx`) with a Markdown (`.md`) copy, both in
  `doc/`, with diagrams.
- **Programming:** SRAM for tests, internal flash for the final design. Write to flash only when
  the user agrees.

## 1. Hardware

| Item | Value |
|---|---|
| Board clock | 12 MHz on ball T9 (`clk12_i`) |
| Reset button | SW2 / PB1 on D10 (`sw2_n_i`, active low, PULLMODE=NONE) |
| LEDs | LED1..LED4 on G14, E14, G15, G13 (`led_n_o[0..3]`, active low) |
| LCD connector | HAT40 (JP5), all LCD signals in bank 1, LVCMOS33 |
| LCD supply | 5 V from HAT pins 2 and 4 (do not back-drive 3.3 V) |
| Programming cable | on-board FTDI, USB2, port FTUSB-0 (channel A) |

LCD pins (port index 0 = LSB = panel bit 2):

| Port | Balls | HAT40 pins |
|---|---|---|
| `lcd_pclk_o` | P15 | 27 (LCD_CLK) |
| `lcd_de_o` | R16 | 28 |
| `lcd_hsync_o` | K16 | 5 |
| `lcd_vsync_o` | J15 | 3 |
| `lcd_bl_o` | G16 | 12 (backlight, drive 1) |
| `lcd_r_o[0..5]` (R2..R7) | K12, J11, N15, K14, L14, M14 | 38, 40, 15, 16, 18, 22 |
| `lcd_g_o[0..5]` (G2..G7) | H13, D16, H15, J12, J13, N16 | 32, 33, 8, 10, 36, 11 |
| `lcd_b_o[0..5]` (B2..B7) | K15, M15, L13, L16, N14, M16 | 7, 29, 31, 26, 24, 21 |

LCD outputs: `IO_TYPE=LVCMOS33 DRIVE=8 SLEWRATE=FAST`. Touch pins (TP_SDA L15, TP_SCL P16,
TP_INT K13) and HAT pins 35/37 are unused. Cross-check the constraint file against Table 1
automatically (expected: 0 mismatches).

## 2. Display timing (verified on the board)

Waveshare's `vc4-kms-dpi-2inch8` overlay timing, portrait 480 x 640:

| | Active | Front porch | Sync | Back porch | Total |
|---|---|---|---|---|---|
| Horizontal (pixel clocks) | 480 | 65 | 30 | 65 | 640 |
| Vertical (lines) | 640 | 25 | 10 | 25 | 700 |

- Pixel clock 26.88 MHz, which gives 60 Hz.
- HSYNC and VSYNC active **low**, DE active high.
- LCD_CLK inverted (`PCLK_INV = 1`): the data changes on the falling edge of LCD_CLK and the panel
  samples on the rising edge (overlay `pixelclk-active = 0`).
- The panel needs no start-up commands from the FPGA: the LCD board starts the ST7701S itself.
  It takes about 5 s after power-on before the first picture appears; the FPGA is already running.

## 3. Design structure

```
top_28rpi                          rtl/top_28rpi.v              connections only, no logic
 |- u_test : lcd_test              rtl/lcd_test/lcd_test.v      test block
 |    |- u_pll : pll_pix           ip/pll_pix                   12 -> 26.88 MHz
 |    '- u_seq : lcd_logo_seq      rtl/lcd_test/lcd_logo_seq.v  AXI4-Stream source, bouncing logo
 '- u_lcd  : dpi666_axis           rtl/dpi666_axis/             DPI666 LCD driver
      |- u_timing : dpi666_timing
      |- u_buf    : dpi666_axis_buf
      '- u_pclk_oddr : ODDRXE
```

Connections in `top_28rpi`: `u_test` gives `pclk` and `rst_n` (used for both `pclk_i` and
`s_axis_aclk` / `rst_n_i` and `s_axis_aresetn`) and the AXI4-Stream (`tdata[17:0]`, `tvalid`,
`tuser`, `tlast`) to `u_lcd`; `u_lcd` returns `tready` and the status `frame_start`, `underrun`,
`sync_err` to `u_test`; `u_lcd` drives the LCD pins; `u_test` drives the LEDs.

### 3.1 LCD driver `dpi666_axis` (rtl/dpi666_axis/)

Ports:

| Port | Dir | Width | Description |
|---|---|---|---|
| `pclk_i`, `rst_n_i` | in | 1 | Pixel clock, active-low reset (asynchronous assert, synchronised release) |
| `s_axis_aclk`, `s_axis_aresetn` | in | 1 | Stream clock (may be asynchronous to `pclk_i`) and reset |
| `s_axis_tdata` | in | 18 | {R[5:0], G[5:0], B[5:0]} |
| `s_axis_tvalid` / `s_axis_tready` | in / out | 1 | Handshake; `tready` low while 2 complete lines are waiting |
| `s_axis_tuser` | in | 1 | Start of frame (pixel 0 of line 0) |
| `s_axis_tlast` | in | 1 | End of line (pixel H_ACTIVE-1) |
| `frame_start_o`, `vblank_o` | out | 1 | Frame pulse, vertical blanking (pclk domain) |
| `underrun_o` | out | 1 | Sticky: a line was not ready in time; that line is shown black |
| `sync_err_o` | out | 1 | Sticky: line length wrong, start of frame in the wrong line, or lines discarded |
| `lcd_pclk_o`, `lcd_de_o`, `lcd_hsync_o`, `lcd_vsync_o`, `lcd_r/g/b_o[5:0]`, `lcd_bl_o` | out | | LCD pins |

Parameters with defaults: `H_ACTIVE` 480, `H_SYNC` 30, `H_BP` 65, `H_FP` 65, `V_ACTIVE` 640,
`V_SYNC` 10, `V_BP` 25, `V_FP` 25, `HS_POL` 0, `VS_POL` 0, `DE_POL` 1, `PCLK_INV` 1, `BL_ON` 1.
Limits: `H_ACTIVE` <= 512, `V_ACTIVE` <= 1023.

Internals:

- **`dpi666_timing`:** h/v counters starting at the sync pulse (sync, back porch, active, front
  porch); registered outputs HSYNC, VSYNC, DE (1 = active), line and pixel index, frame and line
  pulses, `h_cnt_o`, `v_cnt_o`.
- **`dpi666_axis_buf`:** inferred pseudo dual-port EBR, 1024 x 18 (2 banks x 512), write on
  `s_axis_aclk`, registered read on `pclk_i`, address `{bank, pixel[8:0]}`.
- **Stream side:** writes line k into bank k[0] while fewer than 2 lines are waiting
  (`tready = waiting < 2`); counts pixels; `tuser` restarts a line at pixel 0; `tlast` commits the
  line (per-bank start-of-frame flag first, then the line counter). Length errors set `sync_err`.
- **Clock crossing:** 4-bit line counters (written, consumed) crossed Gray-coded through 2-FF
  synchronisers; the per-bank flags and the line data are only read when the counters say they
  are stable.
- **Pixel side:** at `h_cnt == 2` of each active row, decide which line is shown: a line is
  available and its start-of-frame flag equals (display line == 0); latch the bank. Otherwise show
  black and set `underrun` or `sync_err`. Free the bank at `h_cnt == H_END + 2`. Outside the active
  rows, discard waiting lines that have no start-of-frame flag (resynchronisation).
- **Output stage (critical, see section 6):**
  - T2 fabric registers apply the pin polarity:
    `de_lvl <= t_de ? DE_ON : ~DE_ON`, `hs_lvl <= t_hs ? HS_ON : ~HS_ON`,
    `vs_lvl <= t_vs ? VS_ON : ~VS_ON`, and `de_d <= t_de & line_ok` gates the colour.
  - T3 output registers are **plain copies** with `(* syn_useioff = 1 *)` and **no reset**:
    `lcd_hsync_o <= hs_lvl`, `lcd_r_o <= de_d ? rd_data[17:12] : 0`, and so on.
    **No logic between the last fabric register and the I/O register.**
  - LCD_CLK through `ODDRXE` with `D0/D1 = 0/1` for `PCLK_INV = 1` (1/0 for 0), `RST` from the
    synchronised reset.
  - Pipeline from the timing registers to the pins: 3 clocks, equal for data and control.

### 3.2 Test block `lcd_test` (rtl/lcd_test/lcd_test.v)

- **PLL `pll_pix`:** Radiant IP `latticesemi.com:module:pll:3.0.1`, generated into `ip/pll_pix`
  with `gui_config_mode:FREQUENCY; gui_freq_refclk:12.0; gui_fracn_ena:true; gui_clkop_freq:26.88;
  gui_clkop_tol:0.1; gui_clkos_en:false; gui_en_lock_port:true` (result 26.88007 MHz). Ports
  `clki_i`, `clkop_o`, `lock_o`. Integer dividers cannot make this frequency: fractional-N is
  required.
- **Reset:** 2-FF sync of PLL lock and SW2; SW2 debounce of 2^18 clocks (9.8 ms); power-on counter
  of 2^16 clocks (2.4 ms); `rst_n_o` released only with lock, after the counter, and when SW2 is not
  pressed.
- **Video source:** `lcd_logo_seq` on `pclk` (section 3.3), `en_i` tied to 1.
- **LEDs (active low):** LED1 = PLL lock, LED2 = frame heartbeat (`frame_cnt[5]`, counted on
  `frame_start`), LED3 = underrun, LED4 = sync error.

### 3.3 Logo source `lcd_logo_seq` (rtl/lcd_test/lcd_logo_seq.v)

- **Logo file:** `doc/logo.png` (40 x 49 RGBA, transparent background, anti-aliased) is converted
  by `rtl/lcd_test/make_logo_mem.py <png> <mem> 2048 ccw90`:
  - rotate 90 degrees **counter-clockwise** (result 49 wide x 40 high);
  - blend each pixel over black (colour x alpha), so transparent pixels become black;
  - convert RGB888 to RGB666 with rounding: `v6 = min(63, (v * 63 + 127) // 255)`;
  - write one 5-digit hex word `{R,G,B}` per line, row by row (address = y * width + x), padded
    with zeros to 2048 words, into `rtl/lcd_test/logo_rgb666.mem` (567 non-black pixels).
- **Parameters:** `H_ACTIVE` 480, `V_ACTIVE` 640, `LOGO_W` 49, `LOGO_H` 40, `LOGO_DEPTH` 2048,
  `LOGO_FILE` "../rtl/lcd_test/logo_rgb666.mem" (works from `impl_1/` for synthesis and from
  `sim/` for simulation), `STEP` 2, `COLOR_BACK` black.
- **ROM:** `(* syn_romstyle = "block_rom" *) reg [17:0] rom [0:LOGO_DEPTH-1]` with
  `initial $readmemh(LOGO_FILE, rom)` and a **registered** read.
- **Stream:** one pixel per accepted beat, row by row; `tuser` at (0,0), `tlast` at x = 479,
  `tvalid = run & en_i` (run one clock after reset). Because the ROM read is registered, compute the
  ROM address for the pixel offered in the **next** clock (next pixel after an accepted beat,
  otherwise the current one, including the next frame's logo position at the end of a frame), and
  register an "inside logo" flag the same way; `tdata = in_q ? rom_q : COLOR_BACK`. tdata, tuser and
  tlast change only after an accepted beat.
- **Movement:** the logo starts at (0,0) in frame 0. At the end of each frame it moves `STEP` = 2 in
  x and y; when the next step would pass the edge (x > 431 or y > 600) the direction reverses and it
  steps back; at the low edge (position < STEP) it reverses the other way.

## 4. Constraints and project

- **SDC (`constraints/top_28rpi.sdc`):** `create_clock -name clk12 -period 83.333 [get_ports clk12_i]`;
  false paths from `sw2_n_i` and to `led_n_o[*]` and `lcd_bl_o`. The PLL output is derived by the
  tools as `pclk`.
- **PDC (`constraints/top_28rpi.pdc`):** locations and I/O types from section 1. Any constraint that
  names the derived clock `pclk` must be in the PDC, because the PLL clock does not exist when the
  SDC is read.
- **Project `MachXO4C_28RPI.rdf`:** created by `radiant_setup.tcl` (`prj_create` with synthesis
  `synplify`, device LFMXO4-110HC-6BBG256I, performance 6; top `top_28rpi`). Sources:
  `ip/pll_pix/pll_pix.ipx`, `rtl/dpi666_axis/{dpi666_timing,dpi666_axis_buf,dpi666_axis}.v`,
  `rtl/lcd_test/{lcd_logo_seq,lcd_test}.v`, `rtl/top_28rpi.v`, plus the SDC and PDC.

## 5. Verification

Questa OEM via the Radiant simulation libraries. Every testbench needs these instances in its top,
because the MachXO4 `ODDRXE` model refers to them:
`GSR GSR_INST (.GSR(1'b1), .CLK(1'b0), .GSROUT());` and `PUR PUR_INST (.PUR(1'b1));`.

| Testbench | Content | Pass |
|---|---|---|
| `sim/tb_logo.v` | `dpi666_axis` + `lcd_logo_seq`; pclk 26.88 MHz, stream clock 40 MHz asynchronous, about 25 % random idle cycles on `tvalid`; LCD pins sampled on the falling edge of pclk; every displayed pixel compared with a reference built from the same `.mem` file at the expected position | 4 frames, logo at (0,0), (2,2), (4,4), (6,6); 1 228 800 pixel compares, 0 errors; 567 visible pixels per frame; 640 lines; HSYNC low 30 clocks; no underrun or sync error |
| `sim/tb_top.v` | full `top_28rpi` with the PLL simulation model, `sw2_n_i` = 1 | 3 frames pixel-exact (logo at (0,0), (2,2), (4,4)); LED3 and LED4 off |

## 6. Lessons from the original bring-up (do not repeat)

1. **Inverter lost in front of an I/O register.** With the sync polarity applied in the expression
   feeding the I/O register (`lcd_hsync_o <= hs_d ? HS_POL : !HS_POL`), the synthesized netlist was
   correct (`INV -> OFS1P3DX`), but on the hardware HSYNC and VSYNC came out with the wrong polarity
   and the panel only showed its own static column pattern. Keep the I/O registers as plain copies,
   as in section 3.1.
2. **Recognise the panel's own picture.** Static lines along the long (640-pixel) side, also
   present without FPGA video, are the panel's "no valid video" state, not FPGA output: the FPGA
   writes one colour per 480-pixel scanline.
3. **Debugging the pins with Reveal.** Reveal cannot see pins. Pad read-back works: make the
   outputs `BB` pads with `T = 0`, register `BB.O` on pclk into a bus and probe it. A 1 us toggle
   from the 12 MHz clock, synchronised into pclk, measures the pixel clock in samples. The Reveal
   hub needs `ldc_set_sysconfig {JTAG_PORT=ENABLE}` and `IO_TYPE=LVCMOS33` on TCK/TMS/TDI/TDO in the
   PDC. Remove all debug logic afterwards.
4. **Programming.** The batch programmer can report "failed" with an empty transcript although it
   worked: read `%APPDATA%\LatticeSemi\DiamondNG\programmer.log` ("Operation: successful"). The
   flash `.xcf` (`Erase,Program,Verify`, internal flash) must carry the `.jed` checksum (the C field
   at the end of the `.jed`), updated after every rebuild. Chain: LFMXO4-110HC, IDCode 0x712BE043.
5. **Start-up delay.** About 5 s from power-on to the first picture is the LCD board; SW2 (logic
   reset only) restarts the picture instantly.

## 7. Build, program and gates

1. Generate `ip/pll_pix`, create the project, build (synthesis, map, place and route, bitstream).
2. **Gates:** 0 failing endpoints in all corners; I/O placement matches section 1; the netlist shows
   `OFS1P3DX .D(hs_lvl)`, `.D(vs_lvl)`, `.D(de_lvl)`; the synthesis log shows
   `Opening data file ../rtl/lcd_test/logo_rgb666.mem` and the logo block RAMs have non-zero
   initialisation values.
3. Program SRAM, check on the board, then program the internal flash (with the user's agreement)
   and power-cycle.
4. **On the board:** after about 5 s a black screen with the logo, rotated as described, starting at
   the top-left and bouncing; LED1 on, LED2 blinking, LED3 and LED4 off.

## 8. Reference results (original project)

| Item | Value |
|---|---|
| Timing | pclk Fmax 44.4 MHz (26.88 required), clk12 Fmax 150 MHz, 0 failing endpoints |
| Registers | 240 of 10015 (2.4 %), 21 in PIO output cells |
| LUT4 | 634 of 9400 (6.7 %) |
| Block RAM | 7 of 48 (2 line buffer, 5 logo ROM) |
| PLL | 1 of 2 |
| I/O | 33 of 205 sites (29 used, 4 reserved) |
| Estimated power | 106 mW (82 mW static, 24 mW dynamic), 32 mA at 3.3 V, Tj 26.5 C at 25 C ambient (Radiant Power Calculator, typical process, 10 % activity) |
| Bitstream | `.jed` checksum 0x0C7C |

## 9. Reports

Write, in `doc/`, as `.docx` plus `.md`, with diagrams:

- **Project report:** hardware, structure and connectivity (block diagram), block descriptions,
  timing diagram, verification, bring-up history.
- **FPGA usage and power report:** utilisation table and chart, power per supply and per block
  with a chart. Power estimate: run `pwccalwrap -pcf power/MachXO4C_28RPI.pcf -udb
  impl_1/MachXO4C_28RPI_impl_1.udb` (with the Radiant `bin\nt64` and `ispfpga\bin\nt64` folders on
  PATH and `FOUNDRY` set), then `pnmainc` with `pwc_open_project`, `pwc_set_processtype Typical`,
  `pwc_set_ambienttemp 25`, `pwc_set_freq pclk 26.88`, `pwc_set_freq clk12_i_c 12`,
  `pwc_calculate`, `pwc_gen_report`. Without the `pwccalwrap` step the calculator reports an empty
  device.
