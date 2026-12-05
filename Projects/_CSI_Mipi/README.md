# MachXO4C 28RPI CSI Projects: MIPI Camera Streaming

<img src="../../images/XO4C_Mipi_BW.jpg" alt="csi" width="400">

## 1. Introduction

This document describes the three related MIPI CSI-2 camera streaming projects for the Lattice MachXO4 Companion Board Rev A (device LFMXO4-110HC-6BBG256I, speed grade 6, industrial). A Raspberry Pi Camera V2 (Sony IMX219) is received through the board camera connector and shown on a Waveshare 2.8" DPI LCD (480 x 640, RGB666) on the Raspberry Pi 40-pin (HAT40) connector.

The three projects are consecutive stages of one design:

| Stage | Folder | Summary |
|---|---|---|
| 1 | `MachXO4C_28RPI_CSI` | Camera streaming in black and white (RTL only) |
| 2 | `MachXO4C_28RPI_CSI2 color` | Camera streaming in colour (RTL only, frozen release) |
| 3 | `MachXO4C_28RPI_CSI2` | Camera streaming in colour with RISC-V control and a PC dashboard |

Naming note: the stage 2 folder is named `MachXO4C_28RPI_CSI2 color` (with a space), and the stage 3 folder is `MachXO4C_28RPI_CSI2`.

Common data:

- **Tools:** Lattice Radiant 2026.1.1 (all stages); Lattice Propel 2026.1.1 (stage 3).
- **Hardware:** Raspberry Pi Camera V2 (IMX219) on the CSI connector, Waveshare 2.8" DPI LCD (ST7701S) on HAT40, USB cable for programming and UART.
- **Video format:** 640 x 480 at about 60 frames per second, RAW8, 2 data lanes, 288 Mbps per lane.
- **Pixel path:** soft D-PHY receiver, CSI-2 link layer, de-Bayer, display driver `dpi666_axis` (AXI4-Stream).
- **I/O:** all camera signals are on bank 3 and use LVDS25 (bank 3 VCCIO set to 2.5 V in the tool); UART is 3.3 V LVCMOS33.
- **No DSP blocks** exist on this device; all multipliers are built from LUTs.

## 2. Project overview

| Item | CSI (black and white) | CSI2 color | CSI2 (RISC-V and dashboard) |
|---|---|---|---|
| Folder | `MachXO4C_28RPI_CSI` | `MachXO4C_28RPI_CSI2 color` | `MachXO4C_28RPI_CSI2` |
| Picture | Black and white | Colour | Colour |
| Design type | RTL only | RTL only | RISC-V (Propel) plus RTL pixel path |
| Control | Hard-wired RTL | Hard-wired RTL, UART debug console | RISC-V firmware over UART, Python dashboard |
| Date of the saved build | 24 Nov 2026 | 26 Nov 2026 (JEDEC checksum 0x4481) | 29 Nov 2026 (Propel version) |
| Interface | HAT40, CSI | HAT40, CSI | HAT40, CSI, USB-UART |
| Python reader | No | No | Yes (`tools/cam_dashboard.py`) |

## 3. FPGA usage and power (FPGA only)

Values are taken from the project documents and Radiant reports. Power is the Radiant Power Calculator estimate for the FPGA only (25 C ambient, typical process); the camera, panel, back light and board regulators are not included.

| Item | CSI (black and white) | CSI2 color | CSI2 (RISC-V and dashboard) |
|---|---|---|---|
| LUT4 | 3116 of 9400 (33 %) | 4830 of 9400 (51 %) | 6269 of 9400 (67 %) |
| Registers | 1472 of 10015 (15 %) | 2378 of 10015 (24 %) | 3738 of 10015 (37 %) |
| Block RAM (EBR) | 11 of 48 (23 %) | 25 of 48 (52 %) | 43 of 48 (90 %) |
| PLL | 1 of 2 | 1 of 2 | 2 of 2 |
| I/O sites | 44 of 205 (21 %) | 44 of 205 (21 %) | 44 of 205 (21 %) |
| Power, typical activity | 129 mW (12 %) | 148 mW (12 %) | 201 mW (see note) |
| Power, pessimistic activity | 154 mW (25 %) | 191 mW (25 %) | not given |
| Timing | Met; pclk 48.1 MHz against 26.88 MHz | Met; pclk 43.1 MHz against 26.88 MHz | Not stated in the project documents |
| Constraint coverage | 78.4 % | 99.75 % (two camera inputs and LCD outputs waived) | Not stated |

Notes:

- **CSI power:** the Power Calculator could not import the design, so the resource counts were entered by hand and split over the clock domains. The PLL figure (21.9 mW) may be overstated.
- **CSI2 color power:** about 132 mW (12 %) and 176 mW (25 %) without the fixed EFB term of the model.
- **CSI2 power:** 201 mW (110.7 mW static, 90.1 mW dynamic, junction 27.8 C) comes from `doc/power.csv` of 28 Nov 2026. The activity setting is not recorded there. The `FPGA_Usage_and_Power.md` in the CSI2 folder still describes the frozen colour design (51 %, 24 %, 52 %); the RISC-V figures above come from the `.mrp` report in `propel_version/impl_1` (29 Nov 2026).

## 4. Project 1: MachXO4C_28RPI_CSI (black and white)

The first working camera version. The IMX219 is configured over I2C from the FPGA at power-up, and the picture is received, converted and shown in black and white on the panel.

- **Pixel path:** CSI-2 receiver (`csi_dphy_rx`, `csi_rx_core`, lane alignment and merge), sensor initialisation (`imx219_init`), RAW8 line ring and bilinear de-Bayer (`raw8_debayer3x3`) reduced to RGB666, display driver `dpi666_axis`.
- **Test source:** the original test-pattern source (`lcd_block_seq`) is kept as a selectable source for regression.
- **Known findings:** 47 unconstrained endpoints because the 36 MHz byte clock has no generated-clock constraint; camera clock pin M3 is not a dedicated clock input.
- **Documents:** `doc/MachXO4C_28RPI_CSI_BW_Report` (docx, pdf), `doc/FPGA_Usage_and_Power.md`, `doc/CSI_Camera_Design_Plan.md`, `doc/RPI_CAM_V2.md`.
- **Saved state:** the state is kept as `working_BW_2026-11-24` under `versions` of the colour projects.

## 5. Project 2: MachXO4C_28RPI_CSI2 color (colour)

The final hard-wired colour version (frozen on 26 Nov 2026). It adds the complete colour pipeline and automatic exposure.

- **Video:** bilinear de-Bayer, 3 x 3 colour matrix, white balance with hue-preserving highlight clip, gamma. The video window is 480 x 480 pixels, panned across the 640 camera columns (10 s per cycle).
- **Exposure:** automatic exposure and gain follow the average brightness of the frame.
- **Display:** a fixed 240 x 65 pixel, 4-colour logo below the video and a small bouncing logo overlay.
- **Robustness:** self-correcting byte-clock phase ring and a camera watchdog, added after camera stream stops were traced to a ring lock-up.
- **Fragile item:** the crossing from the camera clock to the divided byte clock has almost no hold margin; two builds failed by 1 to 2 ps and passed with another placement seed.
- **Documents:** `doc/Prompt_28RPI_CSI_color.md` (full re-creation prompt), `doc/FPGA_Usage_and_Power.md`, `doc/reference_card` (html, pdf), `doc/color_chart` (html, pdf).
- **Release snapshot:** `versions/release_colour_agc_2026-11-26`.

## 6. Project 3: MachXO4C_28RPI_CSI2 (colour with RISC-V control and dashboard)

The colour design with a RISC-V soft processor managing the camera and colour blocks. The pixel path stays in hardware; control moves to firmware. The complete Propel version is in the subfolder `propel_version`.

- **Processor system:** Propel SoC (`propel_version/soc/csi2_soc`) with UART at 115200, timer, GPIO with the four board LEDs and the camera enable, CPU 24 MHz and APB 12 MHz. The plan selected the RISC-V Nano core.
- **Custom IP blocks (APB, Propel library IP with driver):** `cam_if` (camera power sequence, hardware watchdog, test-pattern shadow, soft I2C master for the camera) and `color_apb` (white balance gains, black level, clip knee, run-time colour matrix).
- **Firmware:** `propel_version/fw/cam_fw`. The serial console provides status line, AGC, gain and exposure, test patterns, solid colours, colour matrix, sensor register read and write and a reset command.
- **Dashboard:** `tools/cam_dashboard.py` (Python with tkinter and pyserial; `--demo` runs without a board, `--selftest` checks the program). It shows the status, controls exposure, gain, white balance, levels and the colour matrix, selects sensor test patterns and reads and writes camera and CPU registers. A screenshot is in `doc/dashboard.png`.
- **Status:** the stages were verified on the board in SRAM and flash on 27 Nov 2026 (user verified); the Propel version was built on 29 Nov 2026. The frozen colour design remains the fallback.
- **Block RAM:** 43 of 48 blocks are used, so little room remains for further blocks.
- **Documents:** `doc/Propel_Integration_Plan.md` (decisions, address map, stages), `doc/Prompt_28RPI_CSI2.md`, `doc/system_block_diagram.png`, `doc/MachXO4_Companion_Camera_Demo_1pager.pdf`.

## 7. Programming and safety

- Program into SRAM with `constraints/program_sram.xcf` (stage 3: `propel_version/program`).
- Program the internal flash only on explicit request, with `program_flash.xcf`. After every rebuild the `JedecChecksum` in the file must equal the checksum of the new `.jed`.
- Always confirm with the owner of the board before reprogramming.

## 8. Compliance and limits

- All power values are estimates from the Radiant Power Calculator, not measurements on the board.
- Third-party terms apply: the Lattice reference design licence in the `reference` folder (RD1146, MachXO2/XO3L) and the Sony IMX219 data sheet terms of use.
- No internal policy number applies to this document and none was supplied.
- The folder `MachXO4C_CSI_DVI` is a separate, newer project and is not covered here.
