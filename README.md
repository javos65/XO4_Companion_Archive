# MachXO4 Companion Board: Lattice Prompt Build Projects

<img src="images/demo_strip.jpg" alt="demostrip" >

## Introduction

This workspace contains a set of projects for the Lattice MachXO4 Companion Board Rev A (device LFMXO4-110HC-6BBG256I, speed grade 6, industrial). The board is new and has no online reference material, so each project was built from the board schematic, the pin-out workbook (XO4_Companion_Mapping.xlsx) and the vendor data sheets only.

<img src="images/front.jpg" alt="demostrip" width="300" ><img src="images/back.jpg" alt="demostrip" width="300" >

All projects were created with the Lattice Prompt approach:

- A written project prompt describes the target hardware, pin map, architecture and rules.
- Claude Code builds the design through the Lattice Prompt MCP tools (Propel SoC and IP configuration, firmware build, Radiant build, timing checks, programming).
- Each project records its decisions and deviations (design plan) and delivers a report. Where a prompt file exists, it can be used to recreate the project from scratch.

Common characteristics:

- Toolchain: Lattice Propel 2026.1.1 and Lattice Radiant 2026.1.1.
- Most projects use a RISC-V SoC (riscv_sm or RISC-V nano) with custom IP blocks and C firmware; five projects are RTL-only.
- The 12 MHz board clock (ball T9), the reset button (D10) and the FTDI UART (B11/A12) are shared by the projects.
- The programming step always requires explicit approval before the board is touched.

## Project overview

External hardware means anything beyond the Companion Board and its USB cable. On-board parts (accelerometer, serial flash, INA236 monitors, LEDs, FTDI bridge) are not counted as external.

| Project | Description | Design type | External hardware | Interface | What external hardware | Python result reader | Custom IP cores |
| --- | --- | --- | --- | --- | --- | --- | --- |
| MachXO4C_28RPI | DPI LCD driver, bouncing logo | RTL only | Yes | HAT40 | Waveshare 2.8" DPI LCD (ST7701S) | No | None (RTL modules dpi666_axis, lcd_test) |
| MachXO4C_28RPI_CSI | MIPI camera streaming, black and white, on DPI LCD | RTL only | Yes | HAT40, CSI | Waveshare 2.8" DPI LCD, Raspberry Pi Camera V2 (IMX219) | No | None (RTL modules csi_rx_core, imx219_init, raw8_debayer3x3, dpi666_axis) |
| MachXO4C_28RPI_CSI2 color | MIPI camera streaming, colour (frozen release) | RTL only | Yes | HAT40, CSI | Waveshare 2.8" DPI LCD, Raspberry Pi Camera V2 (IMX219) | No | None (RTL colour pipeline, automatic exposure) |
| MachXO4C_28RPI_CSI2 | MIPI camera streaming, colour, RISC-V control and PC dashboard | RISC-V | Yes | HAT40, CSI | Waveshare 2.8" DPI LCD, Raspberry Pi Camera V2 (IMX219) | Yes | cam_if, color_apb |
| MachXO4C_ACCEL | Accelerometer read-out with live 3D vector | RISC-V | No | - | - | Yes | fxls8971_i2c |
| MachXO4C_ARDRGB | Rolling ball on LED matrix, steered by accelerometer | RISC-V | Yes | Arduino MKR | Arduino MKR RGB Shield (7 x 12 APA102) | Yes | fxls8971_i2c, mkr_rgb_spi |
| MachXO4C_CSI_DVI | DVI video output through the CSI connector, reusable DVI transmitter IP | RTL only | Yes | CSI (J7) | Adafruit RP2350 HSTX-to-DVI adapter, HDMI monitor | No | dvi_tx |
| MachXO4C_CSI_DVI_Mono1 | Monochrome text monitor on DVI with serial terminal | RISC-V | Yes | CSI (J7) | Adafruit RP2350 HSTX-to-DVI adapter, HDMI monitor | No | DVI_Mon1 |
| MachXO4C_DVI_BASIC | Integer BASIC V2 interpreter on DVI, flash disk drive | RISC-V | Yes | CSI (J7) | Adafruit RP2350 HSTX-to-DVI adapter, HDMI monitor | No | DVI_Mon1 1.1.0, ahbl_ram, IS25LP064A_efb |
| MachXO4C_FLS | Serial flash read, write and erase over EFB SPI | RISC-V | No | - | - | No | IS25LP064A_efb |
| MachXO4C_GROVE_EINK | Tilt display on tri-color e-ink screen | RISC-V | Yes | Grove (J11) | Seeed Grove Triple Color E-Ink 1.54" | Yes | fxls8971_i2c, eink_uart |
| MachXO4C_INA236 | Four-rail power monitor with live PC plot | RISC-V | No | - | - | Yes | INA236_efb, timer_4test |
| MachXO4C_PMOD_OLED | OLED display on Pmod connector | RISC-V | Yes | PMOD | Digilent Pmod OLED | No | oled_4wire |
| MachXO4C_SENSHAT | Sense HAT sensors and joystick over I2C | RISC-V | Yes | HAT40 | Raspberry Pi Sense HAT V2 | Yes | SenseHat_efb |
| MachXO4C_TTS | Text-to-speech with PWM audio output | RISC-V | Yes | Arduino MKR | Adafruit speaker shield | No | tts_apb |
| MachXO4C_TTS_FFT | Speech with FFT spectrum on LEDs, tilt phrases, logo | RISC-V | Yes | Arduino MKR, PMOD | Arduino MKR RGB Shield, Adafruit speaker shield | No | fxls8971_i2c, mkr_rgb_spi, pwm_fft, tts_apb |

## FPGA usage

Usage is taken from the project documents and Radiant reports (percent of the LFMXO4-110HC resources).

| Project | LUT4 fill | Block RAM fill |
| --- | --- | --- |
| MachXO4C_28RPI | 6.7 % | 14.6 % |
| MachXO4C_28RPI_CSI | 33 % | 23 % |
| MachXO4C_28RPI_CSI2 color | 51 % | 52 % |
| MachXO4C_28RPI_CSI2 | 67 % | 90 % |
| MachXO4C_ACCEL | 37 % | 75 % |
| MachXO4C_ARDRGB | 39 % | 79 % |
| MachXO4C_CSI_DVI | 28 % | 6 % |
| MachXO4C_CSI_DVI_Mono1 | 37 % | 48 % |
| MachXO4C_DVI_BASIC | 46 % | 94 % |
| MachXO4C_FLS | 45 % | 75 % |
| MachXO4C_GROVE_EINK | 40 % | 75 % |
| MachXO4C_INA236 | 41 % | 42 % |
| MachXO4C_PMOD_OLED | 40 % | 75 % |
| MachXO4C_SENSHAT | 29 % | 42 % |
| MachXO4C_TTS | 64 % | 75 % |
| MachXO4C_TTS_FFT | 86 % | 96 % |

## Detailed READMEs

| File | Covers |
| --- | --- |
| README_MachXO4C_28RPI_CSI.md | The three camera projects (black and white, colour, colour with RISC-V and dashboard) |
| README_HAT40_projects.md | MachXO4C_28RPI and MachXO4C_SENSHAT (HAT40 connector) |
| README_onboard_projects.md | MachXO4C_ACCEL, MachXO4C_FLS and MachXO4C_INA236 (on-board parts only) |
| README_TTS_projects.md | MachXO4C_TTS and MachXO4C_TTS_FFT |
| README_CSI_DVI_projects.md | MachXO4C_CSI_DVI, MachXO4C_CSI_DVI_Mono1 and MachXO4C_DVI_BASIC |

Not covered by a combined README: MachXO4C_ARDRGB, MachXO4C_GROVE_EINK and MachXO4C_PMOD_OLED. The details for these were given in earlier answers and are not stored in a file in the workspace folder.

## Notes

- Each project folder is self-contained (constraints, custom IP, firmware, Radiant project, release or benchmark folders where applicable).
- Open items such as exact external part lists are given in the individual prompts and reports; this overview only summarises them.
- The overview was compiled from the prompts, usage notes and build reports present in the project folders. Most DOCX and PDF reports were not opened.
- No internal policy number applies to this document and none was supplied.
