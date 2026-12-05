# MachXO4C_PMOD_OLED: OLED Display on the Pmod Connector

<img src="../../images/PMOD_Oled.jpg" alt="pmod" width="400">

## 1. Introduction

This demo runs on the Lattice MachXO4 Companion Board Rev A (device LFMXO4-110HC-6BBG256I, speed grade 6, industrial). A RISC-V SoC (Propel, RISC-V SM) drives a Digilent Pmod OLED (SSD1306, 128 x 32 pixels) through a custom 4-wire SPI peripheral. The project was built with the Lattice Prompt approach, and `doc/PROMPT_XO4_OLED.md` can be used to recreate it from scratch.

## 2. Project facts

| Item | Value |
|---|---|
| Design type | RISC-V (Propel SoC) |
| External hardware | Yes: Digilent Pmod OLED |
| Interface | PMOD connector J14 (SPI mode 0, MSB first) |
| Python result reader | No |
| Custom IP core | `oled_4wire` 1.0.0 (APB slave in VHDL-93, 16 x 9 bit FIFO and SPI shifter) |
| Tools | Lattice Propel 2026.1.1, Lattice Radiant 2026.1.1 |
| Clock | 12 MHz board clock (T9); system clock 24 MHz |
| Console | FTDI channel B (UART), four LEDs on GPIO |

## 3. Connections (J14)

| Signal | FPGA pin | Pmod pin |
|---|---|---|
| CS# | H12 | 1 |
| SDIN | H11 | 2 |
| SCLK | E16 | 4 |
| D/C# | G11 | 7 |
| RES# | G12 | 8 |
| VBATC | F14 | 9 |
| VDDC | F15 | 10 |

- All pins use LVCMOS33.
- VBATC and VDDC switch the display supplies and are active low: driving the pin low turns the supply on. Never tie them high.

## 4. FPGA usage and power (FPGA only)

Source: `doc/XO4_OLED_FPGA_Usage_and_Power.md` (24 November 2026).

| Resource | Used | Fill |
|---|---|---|
| LUT4 | 3768 of 9400 | 40 % |
| Registers | 1959 of 10015 | 20 % |
| Block RAM (EBR) | 36 of 48 | 75 % |
| PLL | 1 of 2 | 50 % |

- **Average power:** about 137 mW (Radiant Power Calculator, default settings), within a range of 115 mW to 169 mW for 5 % to 20 % logic activity.
- **Timing:** the 24 MHz system clock is met, with about 45.1 MHz reached.
- The figures are estimates and exclude the OLED and the board.

## 5. Folder overview

| Path | Content |
|---|---|
| `Soc_HW` | SoC and Radiant project, power and programming files |
| `XO4_SW` | Firmware (`src/main.c`, terminal, BSP) |
| `custom_IP/oled_4wire` | Custom IP source, driver, simulation and plugin |
| `doc` | Prompt, usage and power note, Digilent Pmod OLED material, project report |
| `tools` | `com13.ps1` serial helper |

## 6. Notes

- Programming always requires approval before the board is touched.
- No internal policy number applies to this document and none was supplied.
