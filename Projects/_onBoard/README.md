# MachXO4C Onboard Projects: ACCEL, FLS and INA236

<img src="../../images/Power_Rails.png" alt="ina236" width="400"><img src="../../images/accel_example.png" alt="accel" width="400">

## 1. Introduction

These three projects use only the Lattice MachXO4 Companion Board Rev A (device LFMXO4-110HC-6BBG256I, speed grade 6, industrial) and its USB cable. No external hardware is needed: each project works with a part that is already on the board.

All three were built with the Lattice Prompt approach (Propel SoC and IP configuration, firmware build, Radiant build, timing checks). Each folder holds a prompt file that can be used to recreate the project, and a project report.

Common characteristics:

- **Toolchain:** Lattice Propel 2026.1.1 and Lattice Radiant 2026.1.1.
- **CPU:** RISC-V SM SoC with a custom IP block and C firmware.
- **Clock and reset:** 12 MHz board clock (ball T9), reset button PB1 (D10).
- **Console:** FTDI channel B UART (B11 and A12); channel A is JTAG.
- **I/O:** LVCMOS33; four LEDs on G14, E14, G15 and G13.
- **Programming:** always requires explicit approval before the board is touched.

## 2. Overview

| Project | What it does | On-board part used | Custom IP core | Python reader |
|---|---|---|---|---|
| MachXO4C_ACCEL | Reads the accelerometer and streams X, Y and Z; live 3D vector on the PC | NXP FXLS8971CF accelerometer (I2C address 0x18) | `fxls8971_i2c` | Yes: `scripts/accel_vector3d.py` |
| MachXO4C_FLS | Reads, writes and erases the serial flash; every transaction is reported on the UART | ISSI IS25LP064A serial flash (U7), through the hard EFB SPI controller | `IS25LP064A_efb` | No |
| MachXO4C_INA236 | Measures voltage, current and power of four FPGA supply rails; live plot on the PC | Four INA236A monitors (U19 to U22, I2C 0x40 to 0x43), through the EFB primary I2C | `INA236_efb`, `timer_4test` | Yes: `scripts/ina236_plot.py` |

## 3. FPGA usage and power (FPGA only)

Usage is from the Radiant map and place and route reports of 24 November 2026. Power is the Radiant Power Calculator estimate unless stated otherwise.

| Item | ACCEL | FLS | INA236 |
|---|---|---|---|
| LUT4 | 3508 (37 %) | 4253 (45 %) | 3844 (41 %) |
| Registers | 1608 (16 %) | 2006 (20 %) | 2545 (27 %) |
| Block RAM (EBR) | 36 of 48 (75 %) | 36 of 48 (75 %) | 20 of 48 (42 %) |
| PLL | 1 of 2 | 0 of 2 | 1 of 2 |
| EFB | 0 | 1 | 1 |
| Timing | Met, all corners | Not read for this document | Met, 0 failing endpoints |
| Power | 157 mW (estimate) | 100 mW (estimate) | 233 mW (measured, core rail) |

- **INA236 power:** the 233 mW is measured on the FPGA core rail with the INA236 itself (average over 1262 s, LEDs excluded). Including the I/O rails, the measured total is 265 mW.
- **INA236 load:** the figure includes the `timer_4test` logic load stepping through 0 to 4 units. It is therefore not the power of an idle design.
- **FLS power:** the estimate uses the clocks from the timing constraints (12 MHz system, 3 MHz SPI, 5 MHz TCK) and default activity factors.
- **ACCEL and FLS timing:** the ACCEL report states that timing is met in all corners. I did not extract the FLS timing result.

## 4. Project notes

### MachXO4C_ACCEL

- **Pins:** I2C on B13 (SCL) and A14 (SDA), interrupts on A11 and C11, SA0 on B7 (low gives address 0x18), wake-up on B12.
- **Why a custom I2C IP:** the accelerometer is hard-wired to fabric I/O, so the hardened EFB I2C cannot be used.
- **Python:** `python scripts/accel_vector3d.py --port <COM port>` (or `--list`) needs numpy, matplotlib and pyserial. The script defaults to 19200 baud.
- **Documents:** `doc/PROMPT.md`, `doc/FPGA_usage_and_power.md`, `report` folder.

### MachXO4C_FLS

- **Function:** the EFB SPI controller is reached through the pass-through block `IS25LP064A_efb`, which carries the BSP driver (JEDEC ID, status, read, program, erase, protection).
- **Caution:** erase and write operations act on the on-board serial flash. Check what the flash holds before running them, and note that a whole-chip erase is refused while block protection is active.
- **Folders:** `XO4_FLS_MC` is the SoC and Radiant project, `fw` the firmware, `ip` the IP source and package.
- **Documents:** `doc/MachXO4_FLS_Prompt_2026_1.md`, `doc/XO4_FLS_MC_Resource_Power_Report.md`, project report (docx, pdf, html).

### MachXO4C_INA236

- **Monitors:** U19 (0x40) core, U20 (0x41) bank 2, U21 (0x42) banks 0 and 1, U22 (0x43) banks 4 and 5 at 1.8 V; 10 milliohm shunts. The ALERT pins are not wired.
- **Jumpers:** J19 and J20 select 3.3 V (pins 2-3, as delivered) or 1.2 V (pins 1-2) for their rails.
- **Load:** `timer_4test` is a switchable logic load on its own 120 MHz clock, used to step the core current in a known pattern.
- **Python:** `scripts/ina236_plot.py` (also `ina236_plot.bat`, `requirements.txt`) plots the rails live at 115200 baud (`--baud 19200` for older firmware) and records `rails.csv`.
- **Benchmarks:** the `benchmark` folder holds saved, verified states with a README and checksums.
- **Documents:** `doc/MachXO4_INA236_Prompt_2026_1.md`, `doc/MachXO4_INA236_Utilization_and_Power.md`, project report.

## 5. Compliance and limits

- The power values are Radiant estimates except the INA236 value, which is a board measurement on the core rail.
- Only the project documents named above were read; the DOCX and PDF reports of the three projects were not opened.
- No internal policy number applies to this document and none was supplied.
