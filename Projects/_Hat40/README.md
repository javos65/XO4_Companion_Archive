# MachXO4C HAT40 Projects: MachXO4C_28RPI and MachXO4C_SENSHAT

<img src="../../images/SenseHAT.jpg" alt="SenseHAT" width="400"><img src="../../images/RPI666_LCD.jpg" alt="rpi666_display" width="400">

## 1. Introduction

These two projects use the Raspberry Pi 40-pin (HAT40) connector of the Lattice MachXO4 Companion Board Rev A (device LFMXO4-110HC-6BBG256I, speed grade 6, industrial). Each project drives a different Raspberry Pi accessory through that connector:

- **MachXO4C_28RPI:** a Waveshare 2.8" DPI LCD (ST7701S, 480 x 640, RGB666) shows a logo bouncing around a black screen. The design is RTL only (Radiant, no Propel).
- **MachXO4C_SENSHAT:** a Raspberry Pi Sense HAT V2 is read and driven over I2C by a RISC-V SoC, with results on the FTDI UART.

Related projects on the same connector: the three camera projects (`MachXO4C_28RPI_CSI`, `MachXO4C_28RPI_CSI2 color`, `MachXO4C_28RPI_CSI2`) use the same LCD together with a camera. They are described in `README_MachXO4C_28RPI_CSI.md`.

Both projects were built with the Lattice Prompt approach, and each folder holds a prompt file that can be used to recreate it. Common characteristics:

- **Toolchain:** Lattice Radiant 2026.1.1 (28RPI); Lattice Propel 2026.1.1 and Radiant 2026.1.1 (SENSHAT).
- **Board clock and reset:** 12 MHz on T9, reset button SW2 on D10.
- **Programming:** SRAM for tests; flash only on explicit request. Programming always requires approval before the board is touched.

## 2. Overview

| Item | MachXO4C_28RPI | MachXO4C_SENSHAT |
|---|---|---|
| Function | DPI LCD driver, bouncing logo | Sense HAT sensors and joystick over I2C |
| Design type | RTL only | RISC-V (Propel, `riscv_sm`, `rv32i`) |
| External hardware | Yes: Waveshare 2.8" DPI LCD (ST7701S) | Yes: Raspberry Pi Sense HAT V2 |
| Interface | HAT40 (JP5), all LCD signals in bank 1, LVCMOS33 | HAT40, I2C and joystick interrupt |
| Python result reader | No | Yes: `scripts/accel_vector3d.py` (19200 baud) |
| Custom IP / modules | RTL modules `dpi666_axis`, `lcd_test` | `SenseHat_efb` 1.0.0 |
| Clocks | Pixel clock 26.88 MHz from the PLL | 24 MHz CPU, 12 MHz peripherals |
| Console | None | FTDI USB-UART, 19200 baud, 8N1 |

## 3. MachXO4C_28RPI (DPI LCD)

- **Structure:** a top level `top_28rpi` with two parts: the reusable LCD driver `dpi666_axis` (AXI4-Stream video input, 2-line buffer in block RAM) and the test block `lcd_test` that streams a bouncing 49 x 40 logo.
- **Display:** the DPI666 interface sends 18 colour lines plus pixel clock, data enable and sync signals. The working timing is in the prompt, not in the panel background note `WS_RPI28_LCD.md`, whose 32 MHz settings are not the working ones.
- **Supply:** the LCD is powered with 5 V from HAT pins 2 and 4. Do not back-drive 3.3 V.
- **LEDs:** four board LEDs on G14, E14, G15 and G13 (active low).
- **Simulation:** testbenches are in `sim` (`tb_axis.v`, `tb_dpi666.v`, `tb_logo.v`, `tb_top.v`).
- **Documents:** `doc/prompt_28RPI_Display.md`, `doc/DPI666_LCD_Plan.md`, `doc/MachXO4C_28RPI_Usage_Power.md`, report (docx, md, pdf).

## 4. MachXO4C_SENSHAT (Sense HAT)

- **Sensors on I2C (EFB secondary I2C at 100 kHz):** LPS25H pressure (0x5C), HTS221 humidity (0x5F), LSM9DS1 magnetometer (0x1C) and accelerometer and gyroscope (0x6A), TCS3400 colour sensor (0x39), and the LED matrix driver (0x46, through the ATTINY88).
- **Joystick interrupt:** INT1 enters on ball K14 (active high) and is connected to PIC source 0. The interrupt routine only clears and counts; the main loop does the I2C work.
- **GPIO:** lines 0 to 3 drive the board LEDs, line 5 the HAT reset, line 6 reads INT1.
- **HAT jumpers:** close JP6 (5 V) and JP3 (3.3 V).
- **Custom IP:** `SenseHat_efb` wraps the EFB I2C and carries the BSP drivers; it depends on `lscc_efb`.
- **Documents:** `doc/PROMPT_SenseHat_Project.md`, `doc/Sense Hat Description and Mapping.md`, `doc/FPGA_Usage_and_Power.md`, report (docx, pdf).

## 5. FPGA usage and power (FPGA only)

Sources: the usage and power note of each project (24 November 2026). Power is the Radiant Power Calculator estimate.

| Item | MachXO4C_28RPI | MachXO4C_SENSHAT |
|---|---|---|
| LUT4 | 634 of 9400 (6.7 %) | 2686 of 9400 (29 %) |
| Registers | 240 of 10015 (2.4 %) | 1356 of 10015 (14 %) |
| Block RAM (EBR) | 7 of 48 (14.6 %) | 20 of 48 (42 %) |
| PLL | 1 of 2 | 1 of 2 |
| Timing | Met; pixel clock 44.4 MHz against 26.88 MHz | Met; 0 failing endpoints at 24 MHz |
| Power | 106 mW | about 92 mW (lower bound) |

- **28RPI:** 82 mW static and 24 mW dynamic; the LCD logic itself adds only about 5 mW.
- **SENSHAT:** the Power Calculator could not import the design, so the LUT and register counts were entered by hand. The figure is a lower bound; the project note gives a realistic range of 100 to 130 mW. Measure the supply current on the board for a firm value.
- Both estimates exclude the attached accessory and the board.

## 6. Compliance and limits

- The power values are estimates, not measurements on the board.
- Only the project documents named above were read; the DOCX and PDF reports were not opened.
- No internal policy number applies to this document and none was supplied.
