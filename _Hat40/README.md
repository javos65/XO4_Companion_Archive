# MachXO4C_SENSHAT: Raspberry Pi Sense HAT on the HAT40 Connector

## 1. Introduction

This demo runs on the Lattice MachXO4 Companion Board Rev A (device LFMXO4-110HC-6BBG256I, speed grade 6, industrial). A RISC-V SoC (Propel, `riscv_sm`) reads and drives a Raspberry Pi Sense HAT V2 over I2C and reports on the FTDI UART. The project was built with the Lattice Prompt approach, and `doc/PROMPT_SenseHat_Project.md` can be used to recreate it from scratch.

<img src="../images/SenseHAT.jpg" alt="Description" width="400">

## 2. Project facts

| Item | Value |
|---|---|
| Design type | RISC-V (Propel SoC, no M extension, `rv32i`) |
| External hardware | Yes: Raspberry Pi Sense HAT V2 |
| Interface | HAT40 (40-pin header) |
| Python result reader | Yes: `scripts/accel_vector3d.py` (live 3D vector, 19200 baud) |
| Custom IP core | `SenseHat_efb` 1.0.0 (wrapper around the EFB I2C with the BSP drivers; depends on `lscc_efb`) |
| Tools | Lattice Propel 2026.1.1, Lattice Radiant 2026.1.1 |
| Clocks | 24 MHz CPU, 12 MHz peripherals |
| I2C | EFB secondary I2C (I2C2) at 100 kHz |
| Console | FTDI USB-UART, 19200 baud, 8N1 |
| Memory | 16 KB system memory, firmware about 10 KB |

## 3. Sense HAT devices on the I2C bus

| Address | Device |
|---|---|
| 0x5C | LPS25H pressure and temperature |
| 0x5F | HTS221 humidity and temperature |
| 0x1C | LSM9DS1 magnetometer |
| 0x6A | LSM9DS1 accelerometer and gyroscope |
| 0x46 | LED matrix driver (through the ATTINY88) |
| 0x39 | TCS3400 colour sensor |

- **Joystick interrupt:** INT1 enters on ball K14 (LVCMOS33, active high) and is connected to PIC source 0 (rising edge). The interrupt routine only clears and counts; the main loop does the I2C work.
- **GPIO:** lines 0 to 3 drive the board LEDs, line 5 the HAT reset, line 6 reads INT1.
- **HAT jumpers:** close JP6 (5 V) and JP3 (3.3 V).

## 4. FPGA usage and power (FPGA only)

Source: `doc/FPGA_Usage_and_Power.md`.

| Resource | Used | Fill |
|---|---|---|
| SLICE (after packing) | 2507 of 4700 | 53 % |
| LUT4 | 2686 of 9400 | 29 % |
| Registers | 1356 of 10015 | 14 % |
| Block RAM (EBR) | 20 of 48 | 42 % |
| PLL | 1 of 2 | 50 % |
| EFB | 1 of 1 | 100 % |

- **Power:** about 92 mW estimated (61.3 mW static, 30.4 mW dynamic).
- **Limit of the figure:** the Power Calculator could not import the design, so the LUT and register counts were entered by hand. The value is a lower bound; a realistic figure is roughly 100 to 130 mW. A measurement on the board is needed for a firm value.
- **Timing:** met for the 24 MHz CPU clock, with 0 failing endpoints.

## 5. Folder overview

| Path | Content |
|---|---|
| `soc` | SoC (`sensehat_soc`), creation script and design plan |
| `firmware/sensehat_fw` | Firmware |
| `custom_IP` | `SenseHat_efb` package |
| `constraints` | Pins (`sensehat_soc.pdc`), clocks (`sensehat_soc.sdc`), SRAM and flash programming files |
| `scripts` | `accel_vector3d.py` |
| `doc` | Prompt, usage and power note, HAT mapping, data sheets, schematics, project report |

## 6. Notes

- **Python reader:** `python scripts/accel_vector3d.py --port <COM port>` needs numpy, matplotlib and pyserial.
- **Programming:** SRAM with `constraints/program_sram.xcf`, flash only on explicit request with `program_flash.xcf`. Programming always requires approval before the board is touched.
- No internal policy number applies to this document and none was supplied.
