# MachXO4C_ARDRGB: Rolling Ball on the Arduino MKR RGB Shield

<img src="../../images/MKR_RGB.jpg" alt="MKR" width="400">

## 1. Introduction

This demo runs on the Lattice MachXO4 Companion Board Rev A (device LFMXO4-110HC-6BBG256I, speed grade 6, industrial). An Arduino MKR RGB Shield (ASX00010) is plugged into the Arduino MKR header, and a ball rolls over its 7 x 12 LED matrix, steered by the on-board FXLS8971CF accelerometer. The design is a RISC-V SoC (Propel) with two custom IP cores. The project was built with the Lattice Prompt approach, and `doc/prompt_MKR_RGB.md` can be used to recreate it from scratch.

## 2. Project facts

| Item | Value |
|---|---|
| Design type | RISC-V (Propel SoC, `riscv_sm`) |
| External hardware | Yes: Arduino MKR RGB Shield (84 APA102-2020 LEDs, 7 rows x 12 columns) |
| Interface | Arduino MKR header (J22 and J23) |
| Python result reader | Yes: `scripts/accel_vector3d.py` (3D acceleration vector, default 19200 baud) |
| Custom IP cores | `mkr_rgb_spi` 1.0.0 (APB LED driver), `fxls8971_i2c` 1.0.0 (accelerometer I2C master) |
| Tools | Lattice Propel 2026.1.1, Lattice Radiant 2026.1.1 |
| Clocks | 12 MHz board clock; PLL gives 24 MHz CPU/AHB and 20 MHz APB |
| Console | FTDI channel B UART, 115200 baud, 8N1 |
| Memory | 32 KB system memory |

## 3. Arduino MKR connection

| Signal | FPGA pin | MKR pin | Function |
|---|---|---|---|
| `led_sdi_o` | D14 | A3 (ARD_D18) | Shield LEDSDI (data) |
| `led_cki_o` | D7 | A4 (ARD_D19) | Shield LEDCKI (clock) |

Accelerometer pins (on board): SCL B13, SDA A14, SA0 B7 (low gives address 0x18), wake-up B12. All I/O is LVCMOS33.

Hardware notes:

- **Pin numbering:** the Companion header uses MKR numbering (A3 = ARD_D18, A4 = ARD_D19). The Uno-style mapping gave a dark matrix in the first hardware test and is wrong.
- **Supply:** the 5 V jumper of the Arduino header is required; the 3.3 V jumper is not.
- **Logic level:** the project prompt records that the shield has no level shifter, so the first LED sees 3.3 V levels (`doc/MKR_RGB.md` states that a shifter exists; the prompt reflects the hardware test).
- **Shield jumpers:** JP2 (power selection) is closed by default, so the LEDs draw power from the MKR 5 V rail. Cut it only when an external 5 V supply is fed to JP1, and keep a common ground. JP1 is the cascade output for further APA102 LEDs.

## 4. How it works

- **LED driver `mkr_rgb_spi`:** an APB peripheral with a one-block-RAM pixel buffer for 84 LEDs. One write to the START bit sends a frame (start frame, 84 LED frames, end frame). The clock output is PCLK divided by 2 (10 MHz at 20 MHz), so a full frame takes about 278 microseconds.
- **Pixel format:** each LED word holds a 5-bit brightness and 8-bit blue, green and red values. Chain order is row by row, left to right (index = row x 12 + column).
- **BSP driver:** a frame buffer of 7 x 12 pixels with global brightness (0 to 31), flip options, fill, clear, set pixel, image write and a hue function.
- **Accelerometer:** the custom `fxls8971_i2c` IP reads the sensor; the firmware turns the X and Y values into the movement of the ball.

## 5. FPGA usage and power (FPGA only)

Source: `doc/FPGA_Usage_and_Power.md` (24 November 2026).

| Resource | Used | Fill |
|---|---|---|
| LUT4 | 3624 of 9400 | 39 % |
| Registers | 1681 of 9400 | 18 % |
| Block RAM (EBR) | 38 of 48 | 79 % |
| PLL | 1 of 2 | 50 % |

- **Power:** about 161 mW estimated with the Radiant Power Calculator (85.1 mW static, 75.8 mW dynamic), junction temperature 27.2 C. The estimate excludes the LED shield and the board.
- **Block RAM:** at most 10 blocks remain for future expansion.

## 6. Folder overview

| Path | Content |
|---|---|
| `soc` | SoC creation scripts and Radiant project |
| `fw`, `fw_src` | Firmware (`fw/tests` holds a test README) |
| `custom_IP` | Packages `mkr_rgb_spi` and `fxls8971_i2c` |
| `constraints` | Pins (`xo4_companion_ardrgb.pdc`), timing (`soc_timing.sdc`), SRAM and flash programming files |
| `scripts` | `accel_vector3d.py` |
| `doc` | Prompt, MKR shield notes, usage and power note, APA102 and shield schematics, project report |

## 7. Notes

- **Brightness:** the 84 LEDs can draw a high current at full brightness; keep the global brightness low when powered from USB only.
- **Programming:** SRAM with `constraints/program_sram.xcf`, flash only on explicit request with `program_flash.xcf`. Programming always requires approval before the board is touched.
- The power value is an estimate, not a measurement.
- No internal policy number applies to this document and none was supplied.
