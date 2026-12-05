# MachXO4C_GROVE_EINK: Tilt Display on a Grove Tri-Color E-Ink Screen

<img src="../../images/Xo4 eink2.jpg" alt="eink" width="400">

## 1. Introduction

This demo runs on the Lattice MachXO4 Companion Board Rev A (device LFMXO4-110HC-6BBG256I, speed grade 6, industrial). The on-board FXLS8971CF accelerometer is read by a RISC-V SoC, and the tilt (X and Y) is drawn on a Seeed Grove Triple Color E-Ink 1.54" display (152 x 152 pixels, black, white and red). The screen also shows the MachXO4 logo and text blocks.

The project was built with the Lattice Prompt approach (Propel SoC and IP configuration, firmware build, Radiant build, timing checks). The project source is also published at https://github.com/javos65/XO4_Companion_Archive.

## 2. Project facts

| Item | Value |
|---|---|
| Design type | RISC-V (Propel SoC, riscv_sm) |
| External hardware | Yes: Seeed Grove Triple Color E-Ink 1.54" (SKU 104020129) |
| Interface | Grove connector J11 (UART, 230400 baud, 8N1) |
| Display pins | FPGA TX F16, FPGA RX F12 |
| Python result reader | Yes: `tilt/scripts/accel_vector3d.py` (3D acceleration vector) |
| Custom IP cores | `fxls8971_i2c` (accelerometer I2C master), `eink_uart` (display UART with 16-word FIFOs) |
| Tools | Lattice Propel 2026.1.1, Lattice Radiant 2026.1.1 |
| Clocks | 12 MHz board clock; PLL gives 24 MHz CPU/AHB and 12 MHz APB |
| Console | FTDI channel B, UART at 115200 baud, 8N1 (pins B11 and A12) |

## 3. How it works

- **Sensor:** the FXLS8971 (I2C address 0x18, 100 kHz) is read by the custom `fxls8971_i2c` IP and the `fxls8971` driver.
- **Display protocol:** the Grove module has an on-board STM32 bridge. The host sends `a`, waits for `b`, then streams 2888 bytes for the black plane and 2888 bytes for the red plane (5776 bytes in total). There is no partial update.
- **Refresh limit:** the panel needs about 15 seconds per full refresh, and the vendor recommends at least 180 seconds between refreshes. The firmware refreshes every 240 seconds (`REFRESH_PERIOD_MS`).
- **Driver:** the BSP driver `eink154` holds the screen structure, fonts and protocol. The application in `fw/src/application/main.c` supplies the graphic, the text blocks and the measurement loop.
- **UART handling:** the display UART has a receive buffer limited to its FIFO, and the display sends text while it waits. The driver therefore drains the receiver while it transmits and waits.
- **Modes:** `EINK_MODE` 0 draws a block test (black, red and white blocks); mode 1 draws the screen with logo and text.
- **LEDs:** LED 1 is a heartbeat (500 ms), LED 2 blinks (200 ms) while the display is being programmed.

## 4. FPGA usage and power (FPGA only)

Source: `tilt/doc/power_and_utilization.md`. The power is the Radiant Power Calculator estimate with the routed design loaded (Vcc 3.3 V, 25 C, tool default activity factors). It excludes the display, the accelerometer and the board.

| Resource | Used | Percent |
|---|---|---|
| Logic LUTs | 3779 | 40.2 % |
| Registers | 1739 | 18.5 % |
| EBR blocks | 36 of 48 | 75 % |
| PLL | 1 of 2 | 50 % |
| I/O | 16 | |

| Item | Value |
|---|---|
| Total power | 155.3 mW (85.5 mW static, 69.8 mW dynamic) |
| Largest blocks | PLL 47.2 mW, logic 33.4 mW, EFB 15.5 mW |
| Junction temperature | 27.2 C |

## 5. Folder overview

| Path | Content |
|---|---|
| `tilt/fw`, `tilt/fw_src` | Propel firmware project (`src/application/main.c`, `terminal.c`) |
| `tilt/soc` and `tilt/soc_design_cmds*.tcl` | SoC definition and Radiant project |
| `tilt/ip`, `custom_IP` | Custom IP packages (`eink_uart`, `fxls8971_i2c`) |
| `tilt/constraints` | Pin file `xo4_tilt.pdc`, timing `soc_timing.sdc`, programming files (SRAM and flash) |
| `tilt/gfx` | MachXO4 logo graphic as C source and preview images |
| `tilt/scripts` | `accel_vector3d.py`, `gfx2eink.py` (image to display bytes), `power_calc.tcl`, `rv32i_emu.py` |
| `tilt/release` | Saved versions v1 to v22 (development history, down to the `eink_uart` IP in v22) |
| `doc` | Seeed display notes (`Eink_Seeed_info.md`), data sheets, board schematics, pin map, project report (docx, pdf) |
| `tools` | `com13.ps1` serial helper |

## 6. Using the demo

- **Graphic:** convert an image with `python tilt/scripts/gfx2eink.py` (152 x 152, black and red planes of 2888 bytes each).
- **Accelerometer plot:** `python tilt/scripts/accel_vector3d.py --list` shows the serial ports; `--port COM13` starts the 3D plot. It needs numpy, matplotlib and pyserial. The script defaults to 19200 baud, so check that it matches the baud rate of the firmware you run (the demo console is 115200).
- **Programming:** SRAM with `tilt/constraints/program_sram.xcf`; flash only on explicit request with `program_flash.xcf`. Programming always requires approval before the board is touched.

## 7. Compliance and limits

- The power values are estimates, not measurements on the board.
- Operating range of the display: 0 to 40 C, 40 to 70 % relative humidity. Do not refresh more often than every 180 seconds, as this can damage the panel.
- Third-party terms apply to the Seeed display documentation and to the NXP FXLS8971CF data sheet in `doc`.
- No internal policy number applies to this document and none was supplied.
