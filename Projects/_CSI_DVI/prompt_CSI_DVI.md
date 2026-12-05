# Prompt: rebuild the MachXO4 CSI-to-DVI project from scratch

Use this file as the opening prompt for an AI coding agent, such as Claude Code with the Lattice MCP servers, in an empty project folder. It describes the hardware, the required design, the verification and the known pitfalls, so the agent can rebuild the project without the existing sources.

---

## 1. Goal

Build a Lattice Radiant 2026.1.1 project that sends DVI video from a MachXO4 FPGA through a camera (CSI) connector to an HDMI monitor. The project has five deliverables:

1. A board design: a test pattern streamed over AXI4-Stream into a DVI transmitter, then TMDS output on the CSI connector.
2. The DVI transmitter packaged as a reusable Radiant user IP (`.ipk`) with a configuration wizard.
3. A self-checking Questa testbench for the full chip, plus a 2x2 testbench for the IP alone.
4. Bitstreams that are programmed and confirmed on the board.
5. Documentation in `doc/`.

Work autonomously, using the Lattice MCP tools for IP generation, builds and programming. Ask the user only for hardware observations (monitor picture, LEDs) and before writing to flash.

## 2. Hardware

### Board and tools
- **Board:** MachXO4 Companion board (Rev A), FPGA **LFMXO4-110HC-6BBG256I**.
- **Tools:** Radiant 2026.1.1 at `C:\lscc\radiant\2026.1.1`, with the bundled Questa at `questasim\win64`.

### Adapter
- Adafruit RP2350 22-pin FPC HSTX-to-DVI adapter.
- It is passive: 220 ohm series resistors on all 8 TMDS lines, a 3.3 V to 5 V charge pump, DDC level shifters, and HPD through a divider.
- The monitor terminates each TMDS line with 50 ohm to 3.3 V.

### Connection
- Board connector **J7** (22-pin, 0.5 mm FPC, Raspberry Pi CSI pinout) connects to adapter **CN1**.
- J7 pin n corresponds to CN1 pin 23-n.
- **Safety:** the cable must connect J7-1 (3.3 V) to CN1-22 (3.3 V). A reversed cable shorts 3.3 V to GND. Check continuity before applying power.

### Clocks, programming and UART
- **Clock:** 12 MHz oscillator on ball **T9**.
- **JTAG:** FTDI channel A (`USB2`, port `FTUSB-0`).
- **UART:** FTDI channel B (a COM port on the PC), 115200 baud 8N1.

### Pin assignments

Take the pins from schematic sheet 6. The board's mapping spreadsheet has errors in the CSI section: D2 is P8/T8, not M6/L8.

| Signal | Ball | Bank / standard | Notes |
|---|---|---|---|
| `clk_12m_i` | T9 | LVCMOS33, no pull | 12 MHz |
| `tmds_clk_p_o` / `_n_o` | T7 / R8 | Bank 2, 3.3 V | J7-14/15 to adapter clock |
| `tmds_d_p_o[0]` / `_n_o[0]` | M6 / L8 | Bank 2 | Channel 0 = blue + syncs |
| `tmds_d_p_o[1]` / `_n_o[1]` | R7 / P7 | Bank 2 | Channel 1 = green |
| `tmds_d_p_o[2]` / `_n_o[2]` | P8 / T8 | Bank 2 | Channel 2 = red |
| `hpd_i` | N3 | Bank 3, LVCMOS12, pull-down | HPD through level shifter U6 |
| `csi_lp_i[9:0]` | R1 P2 N2 P1 M3 N1 M1 L2 L3 L1 | Bank 3, LVCMOS12 | See the warning below |
| `uart_rx_i` | B11 | LVCMOS33, pull-up | From the FTDI |
| `uart_tx_o` | A12 | LVCMOS33, DRIVE 8 | To the FTDI |
| `sw2_n_i` | D10 | LVCMOS33, pull-up | SW2, active low, has an RC filter |
| `led_o[3:0]` | G14 E14 G15 G13 | LVCMOS33, DRIVE 8 | Active high |

### Electrical rules
- **TMDS outputs:**
  - Use pseudo-differential LVCMOS33, `DRIVE=12 SLEWRATE=FAST PULLMODE=NONE`.
  - Drive each P and N pin from its own `ODDRXE`, with N given the inverted data, so both stay cycle-matched.
  - **Never use LVDS:** its common mode and swing do not suit a sink terminated to 3.3 V.
- **Bank 3 LP pins (warning):**
  - Every CSI TMDS net is also tied through 49.9 ohm to a Bank 3 pin, and VCCIO3 is fixed at 1.2 V.
  - Declare all ten of these pins as inputs with `IO_TYPE=LVCMOS12 PULLMODE=NONE CLAMP=OFF`, and keep them with `/* synthesis syn_force_pads = 1 */` so the constraints apply. Never drive them.
  - Justification from the MachXO4 data sheet FPGA-DS-02125:
    - Table 3.1: the tri-state input limit is 3.75 V.
    - Table 3.11: LVCMOS12 VIH max is 3.6 V.
    - Bank 3 has no PCI clamp.
- **Lane-rate limit:** bottom-side (Bank 2) pins support only generic DDRX1 output, at most **300 Mbps** (SCLK 150 MHz at -6).
  - 640x480p60 (252 Mbps) is within specification.
  - 1280x720p30 (371.25 Mbps) exceeds it. It works on the bench as an experiment only.
  - 720p60 is impossible on these pins.

## 3. Repository layout to create

```
rtl/          dvi_top.v, axis_test_pattern.v, icon_palette.v, icon_rom.mem,
              uart_tx.v, uart_rx.v, uart_monitor.v
constraints/  dvi_top.pdc, program_sram.xcf, program_flash.xcf
ip/           pll_dvi (480p), pll_720p (720p), dvi_tx_* instances (generated)
ip_src/dvi_tx/ metadata.xml, rtl/dvi_tx.v, plugin/plugin.py,
              doc/introduction.html, README.md   (sources of the .ipk)
ipk/          dvi_tx_1.0.0.ipk
ip_test/      four generated instances for the 2x2 test
sim/          tb_dvi_top.v, sim_filelist.f, models/ (PLL and ODDRXE behavioural models),
              ip_2x2/ (2x2 IP testbench)
scripts/      create_project.tcl, update_sources.tcl, set_timing_check.tcl, png2mem.py
assets/       icon.png (40x49 RGBA)
radiant/      dvi_top.rdf (project), impl_1/
bitstreams/   saved .bit/.jed per tested configuration
archive/      snapshots of proven configurations
doc/          PLAN_DVI_over_CSI.md, prompt.md
```

## 4. Clocking

Generate each PLL with the Radiant IP Catalog PLL module.
- Ports: `clki_i`, `clkop_o`, `clkos_o`, `lock_o`.
- CLKOP is `clk_ser`; CLKOS is `clk_pix`.

| Mode | PLL | VCO | CLKOP (clk_ser) | CLKOS (clk_pix) | Lane rate |
|---|---|---|---|---|---|
| 640x480p60 | `pll_dvi`: 12 MHz x 10.5 | 504 MHz | /4 = 126 MHz | /20 = 25.2 MHz | 252 Mbps |
| 1280x720p30 | `pll_720p`: 12 MHz x 15.46875 | 556.875 MHz | /3 = 185.625 MHz | /15 = 37.125 MHz | 371.25 Mbps |

- `clk_ser` = 5 x `clk_pix`. Each `clk_ser` cycle sends 2 TMDS bits (DDR), so one 10-bit symbol takes 5 cycles.
- Both clocks must come from the same PLL so they stay phase-related. Do not put a false path between them; the pixel-to-serial crossing is timed as synchronous.

## 5. Video timing

| Mode | H active / FP / sync / BP (total) | V active / FP / sync / BP (total) | Sync polarity |
|---|---|---|---|
| 640x480p60 | 640 / 16 / 96 / 48 (800) | 480 / 10 / 2 / 33 (525) | negative |
| 1280x720p30 | 1280 / 110 / 40 / 220 (1650) | 720 / 5 / 5 / 20 (750) | positive |

## 6. DVI transmitter IP `dvi_tx` (user IP `user:ip:dvi_tx:1.0.0`)

### Single RTL file `ip_src/dvi_tx/rtl/dvi_tx.v`

Top module:
`dvi_tx #(INPUT_IF="AXI4-Stream", PIXEL_FMT="RGB888", VIDEO_MODE="640x480p60", RGB_W=8, FIFO_AW=9)`

**Ports:**
- Clocks and reset: `clk_pix_i`, `clk_ser_i`, `rst_n_i` (asynchronous, active low).
- Parallel input: `r_i`/`g_i`/`b_i[RGB_W-1:0]`, `de_i`, `hsync_i`, `vsync_i`, all on `clk_pix_i`.
- AXI4-Stream input:
  - `s_axis_aclk_i`, `s_axis_aresetn_i`.
  - `s_axis_tdata_i[3*RGB_W-1:0]` = {R, G, B}.
  - `s_axis_tvalid_i`, `s_axis_tready_o`, `s_axis_tuser_i` (start of frame), `s_axis_tlast_i` (end of line).
  - `video_locked_o`.
- TMDS outputs: `tmds_clk_p_o/n_o`, `tmds_d_p_o[2:0]`/`tmds_d_n_o[2:0]`.

**Reset:** `rst_n_i` is combined with `s_axis_aresetn_i` in AXI mode. Each clock domain gets its own 4-flip-flop synchronised release.

**AXI4-Stream path:**
- An asynchronous FIFO (gray-code pointers, first-word-fall-through head register) carries 26 bits per entry: 24-bit RGB plus tuser and tlast.
- The internal timing generator (parameters set by VIDEO_MODE) reads one pixel per active cycle.
- It locks when tuser is at the FIFO head at the start of a frame. It drops lock and resynchronises after an underflow, or when tuser or tlast arrives at the wrong position. Expect lock on the second frame after reset.
- One pixel is accepted per beat.

**RGB666:** widen each colour to 8 bits by repeating its top bits, `{c[5:0], c[5:4]}`:
- Implement it as `function [7:0] widen; input [7:0] c; widen = (RGB_W>=8) ? c : (c << (8-RGB_W)) | (c >> (2*RGB_W-8));`.
- Widen before writing to the FIFO.

**TMDS encoder:** standard DVI 1.0 8b/10b with running-disparity balancing. During blanking, send the control tokens: C0/C1 = HSYNC/VSYNC on channel 0, and 00 on channels 1 and 2.

**Serializer:**
- A shared phase counter (0 to 4) in the `clk_ser` domain loads the 10-bit symbols.
- Two bits per cycle go into `ODDRXE` cells, one for P and one (inverted) for N.
- The clock lane sends `10'b00000_11111`.

### Wizard (`metadata.xml` and `plugin/plugin.py`)

**User settings:**
- INPUT_IF: AXI4-Stream or Parallel.
- PIXEL_FMT: RGB888 or RGB666.
- VIDEO_MODE: 640x480p60 or 1280x720p30. A DRC warns about 720p30.
- fifo_depth: 512, 1024 or 2048.

**Hidden derived parameters:**
- `RGB_W` from `fn_rgb_w`.
- `FIFO_AW` from `fn_fifo_aw`.

**"Clock Requirements" group** (read-only advice):
- `clk_pix` and `clk_ser` frequencies.
- Lane rate.
- PLL recipe.
- Stream clock rule: at least `clk_pix`, constrained as an asynchronous clock group.

**Ports:** switch unused interfaces off with `stick_low` / `dangling` expressions, and set widths with `range="(RGB_W-1, 0)"`.

**Pitfalls:**
- Plugin function names must **not** equal setting ids, or ipgen fails with a CircularDependency. Prefix them with `fn_`.
- `PluginUtil.post_warning` is provided by the framework.

### Packaging and installation

1. Package with:
   ```
   $env:FOUNDRY='C:\lscc\radiant\2026.1.1\ispfpga'; ippkg.exe -metadata metadata.xml -rtl rtl/dvi_tx.v -plugin plugin/plugin.py -help_file doc/introduction.html -o ..\..\ipk\dvi_tx_1.0.0.ipk
   ```
   `FOUNDRY` must be set, or ippkg fails.
2. Install the package (MCP `ip_install_radiant`) into `%USERPROFILE%\RadiantIPLocal\user_ip_dvi_tx_1.0.0`. Delete that folder before re-installing the same version.
3. Generate instances (MCP `radiant_ip_generate`) with:
   - vlnv `user:ip:dvi_tx:1.0.0`
   - device `LFMXO4-110HC-6BBG256I`
   - `cfg_values` such as `INPUT_IF:AXI4-Stream; PIXEL_FMT:RGB666; VIDEO_MODE:640x480p60; fifo_depth:512`

   The wrapper module takes the instance name, for example `dvi_tx_480p666`, and its core is instantiated as `dvi_tx_inst`.

## 7. Test pattern `axis_test_pattern.v` (AXI4-Stream source)

### Parameters
- `ICON_FILE`, `H_ACTIVE`, `V_ACTIVE`, `BAR_MUL`, `BAR_SHIFT`, `FADE_MUL`, `FADE_SHIFT`.

### Ports
- `clk`, `rst`.
- `m_axis_tdata[23:0]`, `m_axis_tvalid`, `m_axis_tready`, `m_axis_tuser`, `m_axis_tlast`.

### Picture
- **Bars:** 16 vertical bars.
  - Bar index = `(x*BAR_MUL) >> BAR_SHIFT`.
  - Colours: FFFFFF, FF0000, FF8000, FFFF00, 80FF00, 00FF00, 00FF80, 00FFFF, 0080FF, 0000FF, 8000FF, FF00FF, FF0080, 808080, 404040, 000000.
- **Fade:** `fade = 255 - ((y*FADE_MUL) >> FADE_SHIFT)`, and each colour is `(c*fade) >> 8`.
  - 640x480: BAR 205/13 and FADE 17/5.
  - 1280x720: BAR 1639/17 and FADE 45/7.
- **Icon:**
  - `assets/icon.png`, 40x49 pixels, drawn 1:1.
  - Stored as 4-bit palette indices in one EBR (`rtl/icon_rom.mem`), with a 16-entry ARGB palette in `rtl/icon_palette.v`. Index 0 is transparent.
  - Both files are generated by `scripts/png2mem.py`.
  - Blend: `w = a + (a >= 128)` and `out = (fg*w + bg*(256-w)) >> 8`.
  - Motion: starts at (100, 60) and moves +3 px horizontally and +2 px vertically per frame, bouncing at the edges. The position updates at the end of each frame.

### Pipeline
- Three stages, advanced by `en = !m_axis_tvalid || m_axis_tready`, so back-pressure is fully supported.
- The ROM read is also gated by `en`.

## 8. Top level `dvi_top.v`

### Resets
- Power-on counter in the 12 MHz domain. Registers start cleared by GSR: use counters that count up from 0, not non-zero initial values.
- SW2 goes through a 2-flip-flop synchroniser. Reset is asserted while the button is held and released 10 ms after it is let go.
- `rst_async_n = pll_lock & ~rst_12m`, with a synchronised release into `clk_pix`.

### Video path
- PLL, then `axis_test_pattern` (stream clock `clk_pix`), then the `dvi_tx` instance.
- For an RGB666 instance, pass `{tdata[23:18], tdata[15:10], tdata[7:2]}`.

### LEDs
- **LED1:** PLL lock.
- **LED2:** HPD.
- **LED3:** 1 Hz heartbeat, toggled every 30 frames at 60 Hz or every 15 frames at 30 Hz.
- **LED4:** `video_locked`.

### UART monitor (12 MHz domain, `CLKS_PER_BIT=104`)
- Sends a banner after reset that names the mode, for example `MachXO4 DVI 640x480@60 RGB666 dvi_tx`.
- `s` or Enter prints `LOCK=x HPD=x FRAMES=xxxxxxxx UNLOCKS=xx` (hex values).
- `?` prints help.
- A status line is also sent automatically whenever lock or HPD changes.
- Frames are counted from a frame toggle that is synchronised with 2 flip-flops.

## 9. Constraints (`dvi_top.pdc`)

- `create_clock -name clk_12m -period 83.333 [get_ports clk_12m_i]`. The PLL output clocks are derived automatically and named `clk_pix` and `clk_ser` after the top-level nets.
- `set_clock_groups -asynchronous -group [get_clocks clk_12m] -group [get_clocks {clk_pix clk_ser}]`.
- False paths:
  - From `hpd_i`, `csi_lp_i[*]`, `uart_rx_i` and `sw2_n_i`.
  - To `led_o[*]` and `uart_tx_o`.
- All locations and I/O settings from section 2.
- **TMDS output delay:** no constraint. The link is source-synchronous and the monitor recovers the bit phase, so this is documented as a waiver.

## 10. Verification (must pass before any build)

### Behavioural models
`sim/models/` holds behavioural models of the PLL (CLKOS derived from CLKOP so the two stay phase-aligned) and of `ODDRXE`.

### Full-chip testbench `sim/tb_dvi_top.v`

The testbench decodes the TMDS serial output and checks one complete frame after lock:
- Line length (H_TOT), HSYNC width and polarity, VSYNC width, and V_ACT active lines.
- Every active pixel against an independent reference model of bars, fade and icon blend. For RGB666, compare against the widened value `{c[7:2], c[7:6]}`.
- Running-disparity bounds and control tokens.
- The UART banner and the status line (the testbench sends `s`).
- That the sprite has moved by (+3, +2) on the next frame.
- An SW2 press: the serializer domain is held in reset, and the banner is sent again after release.

The testbench prints `SCOREBOARD: N checks, 0 errors` and `TEST PASSED`.

### Commands
```
vlog -sv -timescale 1ps/1ps -work work -f sim_filelist.f
vsim -c -t 1ps tb_dvi_top -do "run -all; quit -f"
```

### 2x2 IP testbench `sim/ip_2x2`
- Covers AXI4-Stream x {RGB888, RGB666} x {480p, 720p}, using four instances generated from the same `.ipk`.
- Each cell is fed by a stream driver with LFSR-throttled `tvalid` and checked by a TMDS monitor/decoder.
- Gate the pixel-count and disparity checks with `lines_seen > 0`, because the first line is only partly sampled.

## 11. Build and program

### Project
- Create it with `scripts/create_project.tcl` (`prj_create`, device LFMXO4-110HC-6BBG256I).
- Keep sources current with `scripts/update_sources.tcl`, which adds `.ipx` files for the IP and the RTL files.

### Build
- Use MCP `radiant_build_detached` / `radiant_build_wait` with stages `synthesis, map, par, bitstream`.
- Then read the `.twr` and confirm 0 setup and 0 hold errors.

### Timing check setting
- **640x480:** run `scripts/set_timing_check.tcl True`. All checks pass, including the ODDRXE minimum pulse width.
- **720p30:** run it with `False`. The only violation is the ODDRXE SCLK minimum pulse width (150 MHz maximum) against 185.6 MHz.

### Programming
- **SRAM:**
  ```
  pgrcmd -infile constraints\program_sram.xcf -cabletype USB2 -portaddress FTUSB-0
  ```
  The operation is `Fast Configuration`. Confirm success with "Operation: successful" in `%APPDATA%\LatticeSemi\DiamondNG\programmer.log`.
- **Flash:** use `program_flash.xcf`, and only when the user asks. Its `JedecChecksum` must equal the `C` field of the `.jed`.

### Saving
- Save each confirmed configuration to `bitstreams/<name>.{bit,jed}`.
- Snapshot its RTL and testbench under `archive/`.

## 12. Known pitfalls

- **Radiant GUI overwrites the project:** an open Radiant GUI writes its stale project (`.rdf` source list and `.sty` strategy) back when it closes, undoing Tcl edits.
  - Before Tcl project edits, check whether `radiant.exe` has the project open (the window title shows it). If it does, ask the user to close it.
  - After any change, verify the `.rdf` sources and `PROP_TMCHK_EnableCheck` in the `.sty` on disk.
- **`prj_create` changes the working directory:** use absolute source paths.
- **RGB666 colour depth:** an RGB666 link shows visible steps in slow gradients (64 levels per colour, and only 16 for the 0x40 bar). The steps can look like small reversed gradients (Mach bands). This is expected, not a fault. An ordered dither before the 888-to-666 cut would hide it; it was not wanted in this project.
- **Register initial values:** MachXO4 synthesis does not keep non-zero register initial values. Rely on GSR clearing registers to zero instead.

## 13. Acceptance criteria (results from the original project, 2026-12-05)

| Configuration | Simulation | Timing | Board result |
|---|---|---|---|
| Direct 640x480p60, 8 bars | 0 errors | met, all corners | picture OK |
| Direct 640x480p60, pattern v2 (16 fading bars + icon) | 0 errors | met | picture OK |
| IP: AXI4-Stream RGB888 1280x720p30 | 105 M checks, 0 errors | met except ODDRXE pulse width (expected) | picture OK, LED4 on; also in flash |
| IP: AXI4-Stream RGB666 640x480p60 | 35.0 M checks, 0 errors | met, timing check on | picture OK, icon moves, fade steps as expected |
| IP 2x2 testbench (4 instances) | 0 errors in every cell | - | - |

Reference figures:
- About 2,700 LUT4s, about 625 registers and 3 EBRs for the IP-based design.
- The IP alone uses about 530 LUT4s, 268 registers and 2 EBRs.

Ask the user to confirm the monitor picture and the LEDs for each board test. Do not report a hardware result before they do.
