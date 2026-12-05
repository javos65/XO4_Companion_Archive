# Prompt: MIPI CSI-2 camera to DPI666 display on the MachXO4C Companion Board

Use this prompt with an LLM coding tool that has access to Lattice Radiant (2026.1.1), a simulator and the board.
It re-creates the working black-and-white version of 24 Nov 2026 (the current state of this project; bitstream in `impl_1`).

## 1. Goal

- Receive MIPI CSI-2 from a Raspberry Pi Camera V2 (Sony IMX219) on a Lattice MachXO4C Companion Board Rev A.
- Format: 640x480 at about 60 frames per second, RAW8, 2 data lanes.
- Show the picture on the Waveshare 2.8 inch DPI666 panel (480x640 portrait, RGB666) through the existing `dpi666_axis` driver.
- Version 1 is black and white: no de-Bayer, each RAW8 sample is one grey pixel. The video is 480x480 (columns 80..559 of the 640 are kept) and the other 160 display lines are black.
- A bouncing logo (`doc\logo.png`, 40x49, not rotated) is drawn on top of the video as an overlay.

## 2. Board and tools

- Device: LFMXO4-110HC-6BBG256I. Project folder: `C:\lscc\workspace\MachXO4C_28RPI_CSI`. Radiant 2026.1.1.
- Top module `rtl/top_28rpi.v`. Constraints: `constraints/top_28rpi.pdc` and `top_28rpi.sdc`.
- Reference design for the CSI front end: `reference\MIPI_CSI2_Serial2Parallel_Bridge_8Bit_2lane_RAW8_XO3l_V5`.
- Build with the Lattice MCP tools (`radiant_build_detached`, `radiant_build_wait`, `radiant_parse_timing`). Simulate with `simulate_rtl` (testbenches in `sim_csi`).
- Program: SRAM with `constraints\program_sram.xcf` (programmerc, check `%APPDATA%\LatticeSemi\DiamondNG\programmer.log` for "Operation: successful"). Flash only on explicit request, with `constraints\program_flash.xcf`; its `JedecChecksum` must equal the C field of the `.jed` after every rebuild.
- Working rules: ask the user before every reprogramming; SRAM only unless flash is requested; do not spam the serial port (the I2C scan is printed once at start).

## 3. Pins and I/O standards (important)

- All CSI signals are on bank 3 (left side), which is physically 1.2 V. Radiant rejects differential inputs at 1.2 V (DRC 71003015), so the global bank 3 VCCIO is set to 2.5 V in the tool and the CSI pins are constrained LVDS25. Do not debate this.
- `cam_ck_i` M3, `cam_d0_i` L1, `cam_d1_i` L2: LVDS25, DIFFRESISTOR=OFF. The lane polarity is inverted (INV0 = INV1 = 1).
- `cam_scl_io` K5, `cam_sda_io` L4, `cam_en_o` N3: LVCMOS25 (they are level shifted to 3.3 V on the board).
- UART: 3.3 V LVCMOS33 on bank 0.
- Bank 3 only has DDR x1 input registers (IDDRXE). The hardened 7:1 or x4 gearing exists only on the bottom bank 2, and the DDR input register clock is limited to 150 MHz.

## 4. Camera link parameters

- Lane rate (Mbps) = 8 x OP_MPY for the IMX219 (24 MHz / 3 x OP_MPY). OP_MPY = 36 gives 288 Mbps per lane, a 144 MHz DDR clock and a 36 MHz byte clock (clock / 4).
- Sensor registers used (see `rtl/csi/imx219_init.v`, 75 writes): LINE_LEN 8688 (0x0162/0x0163), FRAME_LEN 350 (0x0160/0x0161), exposure 346 (0x015A/B), analog gain 0xD0 (0x0157), orientation 0x02 (0x0172, vertical flip), then 0x0100 = 1.
- Line timing target: one camera line every about 640 pixel clocks of the display (measured `LP` = 0x0280), at about 60 frames per second. A shorter line length makes the 480 lines arrive faster than the display consumes them, which showed as a squeezed picture, a repeated line and a black band.
- The sensor needs a hard power-up if the FPGA is reprogrammed while it is running. `cam_en_o` is held low about 5 ms after reset.
- RAW8 black level is 16. Test pattern registers 0x0600..0x0627 and a cursor ruler (0x060A..0x0611) are available through the `TEST_PATTERN` parameter of `dbg_console` (0 = live video).

## 5. Architecture (all under `rtl/`)

1. `csi/csi_dphy_rx.v`: soft D-PHY receiver, DDR inputs, lane word alignment. `csi2_lane_align.v`, `csi2_lane_merge.v`: two lanes to one byte stream. `csi2_rx_link.v`: sync-byte detection, packet header, frame start / line start / line end, CRC check (the header ECC is not used). `csi_rx_core.v` ties these together.
2. `isp/cam_pipe.v`: write side in the byte clock domain, read side in the pixel clock domain.
   - Each RAW8 sample passes through `gamma8to6.v`: registered block ROM, 0 for values up to 16, else round(63 x ((x-16)/239)^(1/2.2)).
   - Columns 80..559 only. Four line buffers (1024 words x 12 bits, two pixels per word, bank = line number mod 4).
   - Line count is Gray coded across the clock domains. The display never waits for the camera (`bg_ok_o = 1`).
   - Black when the camera is not alive or the line is >= 480. Exposes alive, row-0 pulse, frame counter, line period `lp_o` and a late-line counter.
3. `isp/disp_sync.v`: phase lock of the display frame to the camera row 0. It trims the last display line by up to +-255 clocks, and restarts the display timing when the error is larger than the window. Top level: TARGET 21000, WINDOW 600. The display frame is 640 x 700 pixel clocks.
4. `dpi666_axis/`: existing display driver (AXI4-Stream, two line banks, `adj_i` input to extend the last line of the frame).
5. `lcd_test/lcd_logo_seq.v` and `lcd_test.v`: video source. The logo moves and bounces, `tdata = in_logo ? logo_rom : camera_pixel`. Logo ROM: `logo_rgb666.mem`, made by `make_logo_mem.py doc\logo.png logo_rgb666.mem 2048` (no rotation option), 40 x 49. `.LOGO_W(40), .LOGO_H(49)` in `lcd_test.v`.
6. Clocks: pixel clock 26.88 MHz from a PLL on the 12 MHz input (60.0 Hz display refresh), camera byte clock from the camera clock lane. SDC: camera clock 144 MHz (period 6.944 ns).
7. Control and debug: `dbg/i2c_soft_wb.v` (soft I2C master, EFB-compatible register map, bus recovery with 9 SCL pulses and STOP), `dbg_i2c_scan.v`, `csi/imx219_id.v` (chip ID read: START, 0x20, 0x00, 0x00, repeated start, 0x21, read with ACK, read with NACK and STOP; expect 0x0219), `csi/imx219_init.v` (register table), `dbg_cam_msg.v`, `dbg_console.v`. The EFB I2C does not work for the camera; use the soft master.

## 6. Serial status (115200 baud, COM port of the board)

After start: `XO4 OK`, `I2C2 SCAN: 0x10 0x64`, `FOUND 02`, `CAM ID 0219 OK`, `CAM INIT OK`. Then every 2.5 s: `CSI LK=h FR=hh LP=hhhh ER=hh RA=hh FL=hh RW=hh OV=hh AB=hh`.
Good values: LK 4 or 7, ER 00, LP about 0x0280, RA 01, FL 03, RW F0, OV small.

## 7. Verification

- Simulate the full chain (`sim_csi/tb_video.v`, filelist `filelist_video.f`) with a transmit clock error of +80, -300 and +300 ppm: clean frames, no underrun, no sync error. Also `tb_soft_init.v` (75 writes) and `tb_soft_id.v`.
- Build: timing must be met for the 144 MHz camera clock and the 26.88 MHz pixel clock before programming.
- On the board: stable 480x480 grey picture, logo upright and bouncing over it, serial values as in section 6.

## 8. Lessons learned (do not repeat)

- Camera lines arriving at half the display line period squeeze the picture: measure `LP` first and set LINE_LEN from it (LINE_LEN x 640 / LP).
- A combinational gamma LUT does not route; use a registered block ROM.
- Zero-delay combinational loops between the video source and `bg_ok` hang the display; the source must never wait for the camera.
- Stale line-buffer rows and de-Bayer row timing (646 clocks per row versus 640) caused black lines; the grey version avoids both.
- The display needs the camera row 0 before its first active line; `disp_sync` keeps this with a trim and a restart.

## 9. Next steps (not done)

- Brightness: the picture is dark (static gamma only). Options: adaptive gamma or contrast per frame, or sensor exposure and gain control.
- Colour: re-introduce the de-Bayer (`isp/raw8_debayer3x3.v` exists, currently unused) now that the line timing is understood. Image orientation 0x02 gives Bayer GBRG.

