# Prompt: MIPI CSI-2 camera to DPI666 display on the MachXO4C Companion Board

Use this prompt with an LLM coding tool that has access to Lattice Radiant (2026.1.1), a simulator and the board.
It re-creates the final colour version of 26 Nov 2026 (the frozen state of this project; bitstream in `impl_1`, written to the board flash, JEDEC checksum 0x4481; a release snapshot is in `versions\release_colour_agc_2026-11-26`).

## 1. Goal

- Receive MIPI CSI-2 from a Raspberry Pi Camera V2 (Sony IMX219) on a Lattice MachXO4C Companion Board Rev A.
- Format: 640x480 at about 60 frames per second, RAW8, 2 data lanes.
- Show the picture in colour on the Waveshare 2.8 inch DPI666 panel (480x640 portrait, RGB666) through the existing `dpi666_axis` driver.
- Video: bilinear de-Bayer, colour matrix, white balance with hue-preserving highlight clip, gamma. The video is 480 pixels wide and 480 lines high (a 480 pixel window of the 640 columns) and sweeps from the left edge to the right edge and back (10 s per cycle).
- Automatic exposure and gain: the sensor exposure and analog gain follow the average brightness of the full camera frame.
- Below the video (lines 480..639) a fixed logo of 240x65 pixels, 4 colours, is shown centred (columns 120..359, lines 527..591).
- A small bouncing logo (`doc\logo.png`, 40x49, not rotated) is still drawn on top of everything as an overlay (the original display test).

## 2. Board and tools

- Device: LFMXO4-110HC-6BBG256I (no DSP blocks: every multiplier is built from LUTs). Project folder: `C:\lscc\workspace\MachXO4C_28RPI_CSI2`. Radiant 2026.1.1.
- Top module `rtl/top_28rpi.v`. Constraints: `constraints/top_28rpi.pdc` and `top_28rpi.sdc`.
- Reference design for the CSI front end (comparison only, see the licence note in section 10): `reference\MIPI_CSI2_Serial2Parallel_Bridge_8Bit_2lane_RAW8_XO3l_V5`.
- Build with the Lattice MCP tools (`radiant_build_detached`, `radiant_build_wait` with `project_dir`, `radiant_parse_timing`). Simulate from `sim_csi` (see section 7).
- Program: SRAM with `constraints\program_sram.xcf`. Flash only on explicit request, with `constraints\program_flash.xcf`; its `JedecChecksum` must equal the C field of the `.jed` after every rebuild (final build: 0x4481). `radiant_program` needs `work_dir`, `rdf_path`, `xcf_path`, `confirm=True` and, because the project file has the same timestamp as the bitstream, `force=True`.
  - The tool often reports "failed" because it does not see its own success marker. The check is `%APPDATA%\LatticeSemi\DiamondNG\programmer.log`: "Operation: successful".
  - A transient "Error communicating with FTUSB cable" happens now and then (at the JTAG ID read, but also during a flash write); repeat the whole call. After a failed flash write always repeat until it succeeds, because the flash content is uncertain in between.
- Working rules: ask the user before every reprogramming; SRAM unless flash is requested; do not spam the serial port (the I2C scan is printed once at start).

## 3. Pins and I/O standards (important)

- All CSI signals are on bank 3 (left side), which is physically 1.2 V. Radiant rejects differential inputs at 1.2 V (DRC 71003015), so the global bank 3 VCCIO is set to 2.5 V in the tool and the CSI pins are constrained LVDS25. Do not debate this.
- `cam_ck_i` M3, `cam_d0_i` L1, `cam_d1_i` L2: LVDS25, DIFFRESISTOR=OFF. The lane polarity is inverted (INV0 = INV1 = 1).
- `cam_scl_io` K5, `cam_sda_io` L4, `cam_en_o` N3: LVCMOS25 (they are level shifted to 3.3 V on the board).
- UART: 3.3 V LVCMOS33 on bank 0.
- Bank 3 only has DDR x1 input registers (IDDRXE). The hardened 1:8 / 7:1 / x4 gearing and the edge clocks exist only on the bottom bank 2 (data sheet FPGA-DS-02125 v1.0, sections 2.4 and 2.8), and the DDR input register clock is limited to 150 MHz.

## 4. Camera link parameters

- Lane rate (Mbps) = 8 x OP_MPY for the IMX219 (24 MHz / 3 x OP_MPY). OP_MPY = 36 gives 288 Mbps per lane, a 144 MHz DDR clock and a 36 MHz byte clock (clock / 4).
- Sensor registers used (see `rtl/csi/imx219_init.v`, 75 writes): software reset 0x0103 = 1 first, then a 10 ms pause; LINE_LEN 8688 (0x0162/0x0163), FRAME_LEN 350 (0x0160/0x0161), exposure (0x015A/B), analog gain (0x0157), orientation 0x03 (0x0172: bit 0 horizontal mirror, bit 1 vertical flip), then 0x0100 = 1. The exposure and gain written by the sequence are the current values of the automatic control (start: 346 lines, code 208).
- Orientation and Bayer order belong together: 0x02 (vertical flip) gives GBRG (`BAYER_ORDER` 2); 0x03 (both) gives BGGR (`BAYER_ORDER` 3, the current setting). Changing one needs the other.
- Line timing target: one camera line every about 640 pixel clocks of the display (measured `LP` = 0x0280), at about 60 frames per second. A shorter line length makes the 480 lines arrive faster than the display consumes them, which showed as a squeezed picture, a repeated line and a black band.
- `cam_en_o` is held low about 5 ms after reset, and 0.57 s by the watchdog (section 5, item 8). It does not reset the sensor.
- RAW8 black level is 16. Test pattern registers 0x0600..0x0627 and a cursor ruler (0x060A..0x0611) are available through the `TEST_PATTERN` parameter of `dbg_console` (0 = live video).

## 5. Architecture (all under `rtl/`)

1. `csi/csi_dphy_rx.v`: soft D-PHY receiver, DDR inputs, lane word alignment, byte clock. **The one-hot phase ring that divides the camera clock by 4 is self-correcting** (a 1 is shifted in when the three low bits are zero). `csi2_lane_align.v`, `csi2_lane_merge.v`: two lanes to one byte stream. `csi2_rx_link.v`: sync-byte detection, packet header, word count check (WC = 640), frame start / line start / line end, CRC check (the header ECC is not used). `csi_rx_core.v` ties these together.
2. `isp/cam_pipe.v`: write side in the byte clock domain, read side in the pixel clock domain. Parameters set in `top_28rpi.v`: `BAYER_ORDER` 3, `GAIN_R` 52, `GAIN_G` 19, `GAIN_B` 43 (white balance in 1/16 steps, 16 = 1.0), the nine colour matrix coefficients, `PAN` 1, `PAN_STEP` 850000.
   - `raw8_linering.v`: four raw lines, full 640 columns, Gray coded line count across the clock domains.
   - Brightness measure: the sum of all raw samples of a frame (byte clock domain), latched at the next frame start and passed to the pixel clock domain with a toggle; result = sum / 2^18, about 0.85 x the average raw value (`bright_o`, one pulse per frame).
   - `raw8_debayer3x3.v`: bilinear 3x3 de-Bayer, one output row per request, one pixel per clock. The column window (`cf_i`, `cl_i`) is a runtime input latched per row. The Bayer colour is taken from the absolute column number, so any window start works. A row is produced as soon as the next camera line is complete, independent of the display.
   - `isp/ccm3x3.v` (3 clocks): 3x3 colour matrix, signed coefficients in 1/64 steps; rows add up to 64 so grey, white and the black level are unchanged. Current matrix: R row 94, -20, -10; G row -18, 92, -10; B row -10, -20, 94 (saturation 1.625 plus less green in red areas).
   - `isp/wb_norm_gamma.v` (7 clocks): removes the black level, applies the white balance gains without clipping each channel, then scales all three channels together when the largest exceeds the range (reciprocal table `recip.mem`), so a saturated red keeps its hue instead of turning orange; black level back; `gamma8to6.v` (registered block ROM, 1/2.2).
   - RGB line RAM: four rows of RGB666, 2048 x 18. Control signals are delayed 10 clocks to match (`LAT`).
   - Pan: a window position that moves one pixel every `PAN_STEP` pixel clocks between column offsets 1 and 159 and back (158 steps each way; 850000 clocks = 31.6 ms per pixel, 10 s per cycle at 26.88 MHz). The window is taken over at each frame start.
   - 'fresh' gate (`bg_ok_o`): the video source fetches display lines 0 and 1 of the next frame early; they would show the previous frame. A line is released only after its RGB row of the new frame is ready (registers only, no combinational loop). It is high when the camera is not alive.
   - `isp/logo_rom.v` (generated, see section 11): the fixed logo below the video.
   - Black video when the camera is not alive. Exposes alive, row-0 pulse, frame counter, line period `lp_o`, late-line counter and de-Bayer overrun counter.
3. `isp/disp_sync.v`: phase lock of the display frame to the camera RGB row 0. It trims the last display line by up to +-255 clocks, and restarts the display timing when the error is larger than the window. Top level: TARGET 21000, WINDOW 600. The display frame is 640 x 700 pixel clocks.
4. `dpi666_axis/`: display driver (AXI4-Stream, two line banks, `adj_i` input to extend the last line of the frame).
5. `lcd_test/lcd_logo_seq.v` and `lcd_test.v`: video source. The small logo moves and bounces, `tdata = in_logo ? logo_rom : background`. Logo ROM: `logo_rgb666.mem`, made by `make_logo_mem.py doc\logo.png logo_rgb666.mem 2048`, 40 x 49.
6. Clocks: pixel clock 26.88 MHz from a PLL on the 12 MHz input (60.0 Hz display refresh), camera byte clock from the camera clock lane. SDC: camera clock 144 MHz (period 6.944 ns), `csi_bclk` as generated clock on the net (`[get_nets csi_bclk]`), camera clocks asynchronous to clk12 and pclk.
7. Control and debug: `dbg/i2c_soft_wb.v` (soft I2C master, bus recovery with 9 SCL pulses and STOP), `dbg_i2c_scan.v`, `csi/imx219_id.v` (chip ID read, expect 0x0219), `csi/imx219_init.v` (register table; after the init it also performs run-time writes of the analog gain and, as two writes, the exposure, queued so that none is lost), `dbg_cam_msg.v`, `dbg_console.v`. The EFB I2C IP is not used; the soft master drives the camera.
8. `isp/agc.v`: automatic exposure and gain from `bright_o`. Every 6 frames (about 0.1 s): target 60, dead band +-6. Too bright: lower the gain code first (0 = 1.0x), then shorten the exposure (down to 2 lines). Too dark: lengthen the exposure first (up to 346 lines), then raise the gain code (up to 232 = 10.7x, the sensor limit). Step size grows with the error. It requests a write of both registers after every update.
9. Camera watchdog (`dbg_console.v`): if the alive flag stays low for about 1.25 s after the initialisation finished, `cam_en` is held low for about 0.57 s (camera power cycle), then the initialisation (with software reset) runs again. The restarts are counted and printed as `RS`. With the self-correcting ring it should never trigger in normal use.

## 6. Serial status (115200 baud)

- COM port: the board's USB chip appears as two ports; the serial output is on the higher one (COM19 on 25 Nov 2026; it was COM13 before a USB reconnect). The other one is the programming channel. The monitor script is `tools\serial_mon.ps1 -Port COMxx`.
- After start: `XO4 OK`, `I2C2 SCAN: 0x10 0x64`, `FOUND 02`, `CAM ID 0219 OK`, `CAM INIT OK`. Then every few seconds: `CSI LK=h FR=hh LP=hhhh ER=hh EX=hh FL=hh AV=hh RS=hh GN=hh`.
- Good values: LK 4 or 7, ER 00, LP about 0x0280, FL 03, RS 00. EX is the exposure divided by 2 in lines (0xAD = 346, maximum). AV is the measured brightness (target 0x3C, band 0x36..0x42). GN is the analog gain code (gain = 256 / (256 - GN): 0xD0 = 5.3x).
- FR is the frame counter of the byte clock domain. If it does not return to zero after a reset, the byte clock is dead.
- FL bits: 0 alive, 1 late line, 2 skew, 3 CRC seen, 4 display underrun, 5 display sync error.

## 7. Verification

- Simulate from `sim_csi`:
  `cmd /c ".\run_sim.cmd --tool oem --device lfmxo4 --radiant C:\lscc\radiant\2026.1.1 --oem_lib --filelist ./filelist_X.f --top tb_X --timescale 1ns/1ps --mfcu macro --clean"` with these pairs: `filelist_video.f` and `tb_video` (add `--define RAMP_TEST` for the exact de-Bayer check; 15 clean frames, no underrun, no sync error, transmit clock error +80, -300 and +300 ppm), `filelist_logo.f` and `tb_logo` (15600 pixels inside the logo box, none outside), `filelist_agc.f` and `tb_agc` (exposure and gain order), `filelist_ccm.f` and `tb_ccm`, `filelist_wbn.f` and `tb_wbn`, `filelist_ring.f` and `tb_ring` (all 16 start states of the phase ring recover), `filelist_soft_init.f` and `tb_soft_init` (75 writes and the run-time gain and exposure writes against an I2C slave model), `filelist_soft_id.f` and `tb_soft_id`. The display driver bench is `sim\tb_axis.v` (`sim_axis_filelist.f`, with `lcd_block_seq.v` in `sim`).
  - The video simulations use neutral colour settings and no pan, so they check geometry and timing, not the look of the picture.
- Build: timing must be met for the 144 MHz camera clock and the 26.88 MHz pixel clock before programming. Check all corners (setup 100 C and -40 C, hold -40 C).
- On the board: stable colour picture sweeping sideways and back, logo centred below it, brightness following the light, serial values as in section 6, RS 00.

## 8. Lessons learned (do not repeat)

- Camera lines arriving at half the display line period squeeze the picture: measure `LP` first and set LINE_LEN from it (LINE_LEN x 640 / LP).
- A combinational gamma LUT does not route; use a registered block ROM.
- Zero-delay combinational loops between the video source and `bg_ok` hang the display; the source must never wait for the camera. Use a gate that is a function of registers only.
- De-Bayer row timing (646 clocks per row versus 640 for the display) caused black lines when the de-Bayer sat in the display path. Decouple it: produce rows into a line RAM, read them later.
- Test with a pattern that changes per frame; a flat test hid the stale-line bug for a long time.
- The generated clock `csi_bclk` must be defined on the net, not on a register pin.
- **Never use a plain one-hot ring without self-correction on a clock that can glitch.** The byte clock divider (a free-running ring, no reset) could lock up in an illegal state after a disturbance of the camera clock pin, which stopped the byte clock for good: the picture went black, FR froze, a software or `cam_en` restart did nothing, and only a reconfiguration of the FPGA helped. It was triggered by sudden changes of the picture. The fix is the self-correcting ring.
- A per-channel clip after a large white balance gain turns saturated colours into orange (the red channel clipped at about a third of the raw range). Use a hue-preserving clip: scale all channels together.
- The device has no DSP blocks; each general multiplier costs many LUTs. Constant coefficients are cheap, run-time coefficients are not (about 900 LUT4 for a run-time 3x3 matrix).
- The mapper crashed ("Invalid equation split") on one large ROM. Split it into explicit block RAM slices (4096 x 2 bit each) with a registered read.
- A 2 ps hold violation appears in the crossing from `cam_ck` (`h0_reg`) to the divided byte clock (`r0`) with almost any change. It is cleared by changing the PAR cost table (`PROP_PAR_PlcStCostTblParDes`, now 3) and hold correction (`PROP_PAR_ImposeHoldTimeCorrect`, now True), which are saved in the project strategy.
- Programming the SRAM does not survive a power cycle; after a power cycle the board runs the flash content. Check the field labels of the serial status to see which build runs.
- Do not delete generator scripts (`assets\make_*.py`) during a cleanup; an empty-looking size in KB is not an empty file.

## 9. Camera stop: resolved cause

- Seen several times after one to two minutes of running, mostly after sudden changes of the picture: the camera stream stopped (no CRC errors), LK = 0, FL = 32, FR frozen. A reset, the software reset of the sensor and a power cycle of the sensor through `cam_en` did not help (the sensor answered on I2C); only reprogramming or a full power cycle did.
- Cause: the lock-up of the byte clock phase ring (section 8). Fixed on 26 Nov 2026. Since then several sudden light changes (light on and off, bright and dark) ran without a stop and with RS 00. A long unattended run has not been completed, so the fix is not yet proven over hours.
- The watchdog with the power cycle of the sensor stays as a safety net.

## 10. Licence and compliance note

- The Lattice reference designs in `reference\` (RD1146 and the MIPI CSI-2 bridge) are provided under the Lattice Reference Design License Agreement. They were used to compare the architecture only. None of their files is part of this project's build (see the source list in `MachXO4C_28RPI.rdf`).
- Device facts in this document come from the MachXO4 data sheet FPGA-DS-02125 v1.0 (December 2025).
- Pricing and ordering questions are handled by the Lattice sales team.

## 11. Logo below the video

- Source: `assets\logo_source.png` (transparent PNG). `assets\make_logo_idx.py logo_source.png ..\rtl\isp` tight-crops it, resizes it to 240 pixels wide (65 high), blends it over black and maps every pixel to the nearest of 4 fixed colours (black, gold, white, dark gold for the edges).
- It writes `rtl/isp/logo_idx_0..4.mem` (2 bits per pixel, row stride 256), `logo_pal.mem` (4 palette words) and the module `rtl/isp/logo_rom.v` (generated; position, size and slices are baked in: XS 120, YS 527, W 240, H 65). Do not edit the module by hand; change the script and regenerate.
- The reciprocal table of the highlight clip is generated by `assets\make_recip.py ..\rtl\isp\recip.mem`.
- The memory files are read with `$readmemh("../rtl/isp/...")`, relative to the Radiant `impl_1` and to `sim_csi`.
- Resources: 5 block RAMs.

## 12. Project folder after the cleanup (26 Nov 2026)

- Kept: `rtl`, `ip` (only `pll_pix`), `constraints`, `assets`, `sim`, `sim_csi`, `sim_dbg`, `sim_top` (benches, filelists and run scripts only), `tools`, `program`, `source`, `doc`, `reference`, `impl_1` (final build), `versions` (the black-and-white snapshot of 24 Nov and the final release snapshot).
- Removed: over 150 old build logs and stage scripts, Reveal and debug captures, the unused probe project, the old non-AXI display driver (`rtl\dpi666_lcd`) and its test pattern, the superseded `sat8.v` and `wb_gamma.v`, the unused EFB I2C IP and older IP packages, simulation work folders. A full backup of the folder before the cleanup is `C:\lscc\workspace\MachXO4C_28RPI_CSI2_backup_before_cleanup_20261126.zip`.
- The cleaned project was rebuilt and reproduced the programmed bitstream (checksum 0x4481, same resources and timing); all test benches pass.

## 12a. Status and power estimate (26 Nov 2026)

- Bench status: camera stable, colours accepted by the user.
- Resources: LUT4 4830 (51 %), registers 2378 (24 %), block RAM 25 of 48 (52 %), PLL 1 of 2, I/O 44 of 205.
- Power estimate (Radiant Power Calculator, 25 C ambient): 148 mW typical (activity factor 12 %: 85.7 mW static, 62.2 mW dynamic), 191 mW pessimistic (25 %); about 132 and 175 mW without the fixed EFB term of the model. Junction temperature 27 C. The black-and-white build was 129 mW, the increase is dynamic power of the colour pipeline. It is a tool estimate from hand-split counts, not a measurement. Details: `doc\FPGA_Usage_and_Power.md`, section 3; scripts and reports in `tools\power`.

## 13. Next steps (not done)

- Long unattended run (hours) with `RS` observed, to prove that the lock-up is gone.
- Make the camera clock crossing robust (launch the first stage on the opposite clock edge) instead of relying on placement luck.
- Colour: the red is better but not final; live adjustment of the matrix over the serial port (about 900 LUT4) would speed up the tuning; a calibrated matrix needs a professionally printed chart (`doc\color_chart.pdf` is for relative judgement only).
- Image quality: RAW10 (better shadows, needs a new unpacker and 10-bit processing), output dithering to 6 bits.
- Optional: single-bit header ECC correction and a counter for dropped (wrong-length) packets; limit the shortest exposure to a multiple of the mains period if flicker shows under artificial light.
