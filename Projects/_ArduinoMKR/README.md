# Arduino MKR Projects for the MachXO4 Companion Board

## 1. Introduction

The Companion Board has an Arduino MKR header (J22 and J23). This folder holds the two projects that use it. Both run on the Lattice MachXO4 Companion Board Rev A (device LFMXO4-110HC-6BBG256I, speed grade 6, industrial) and were built with the Lattice Prompt approach: a written prompt, Claude Code with the Lattice Prompt MCP tools, and timing and topology checks after every build.

| Project | Archive | What it does |
|---|---|---|
| MachXO4C_ARDRGB | `Projects/MachXO4C_ARDRGB.zip` | An Arduino MKR RGB Shield is plugged into the header. A RISC-V SoC rolls a ball over its 7 x 12 LED matrix, steered by the on-board accelerometer. |
| MachXO4C_ARD_COMPANION (VICII Companion Chip) | `Projects/MachXO4C_ARD_COMPANION.zip` | An Arduino MKR1000 is plugged into the header. The FPGA becomes a video companion chip in the style of the Commodore VIC-II, with DVI output. The MKR controls it over SPI and runs the RAMio game. |

Common characteristics:

- **Toolchain:** Lattice Propel and Lattice Radiant 2026.1.1.
- **Clock and reset:** 12 MHz board clock (ball T9), reset button SW2 (D10), FTDI UART on B11 and A12.
- **I/O:** LVCMOS33; four board LEDs on G14, E14, G15 and G13.
- **Programming:** always requires explicit approval before the board is touched.

## 2. Project 1: MachXO4C_ARDRGB (rolling ball on the MKR RGB Shield)

<img src="../../images/MKR_RGB.jpg" alt="MKR RGB shield" width="400">

A ball rolls over the 7 x 12 LED matrix of the Arduino MKR RGB Shield (ASX00010, 84 APA102-2020 LEDs). The design is a RISC-V SoC (Propel, `riscv_sm`) with two custom IP cores.

| Item | Value |
|---|---|
| Design type | RISC-V (Propel SoC) |
| External hardware | Arduino MKR RGB Shield |
| Interface | Arduino MKR header (J22 and J23) |
| Python result reader | Yes: `scripts/accel_vector3d.py` (3D acceleration vector, default 19200 baud) |
| Custom IP cores | `mkr_rgb_spi` 1.0.0 (APB LED driver), `fxls8971_i2c` 1.0.0 (accelerometer I2C master) |
| Clocks | 12 MHz board clock; PLL gives 24 MHz CPU/AHB and 20 MHz APB |
| Console | FTDI channel B UART, 115200 baud, 8N1 |
| Memory | 32 KB system memory |

**MKR connection**

| Signal | FPGA pin | MKR pin | Function |
|---|---|---|---|
| `led_sdi_o` | D14 | A3 (ARD_D18) | Shield LEDSDI (data) |
| `led_cki_o` | D7 | A4 (ARD_D19) | Shield LEDCKI (clock) |

Accelerometer pins (on board): SCL B13, SDA A14, SA0 B7 (low gives address 0x18), wake-up B12.

**How it works**

- **LED driver:** `mkr_rgb_spi` is an APB peripheral with a one-block-RAM pixel buffer for 84 LEDs. One write to the START bit sends a frame; the clock is PCLK divided by 2 (10 MHz), so a frame takes about 278 microseconds.
- **Pixel format:** a 5-bit brightness and 8-bit blue, green and red values per LED. Chain order is row by row, left to right.
- **Accelerometer:** `fxls8971_i2c` reads the sensor; the firmware turns X and Y into the movement of the ball.

**Hardware notes**

- **Pin numbering:** the Companion header uses MKR numbering (A3 = ARD_D18, A4 = ARD_D19). The Uno-style mapping gave a dark matrix in the first hardware test and is wrong.
- **Supply:** the 5 V jumper of the Arduino header is required; the 3.3 V jumper is not.
- **Logic level:** the project prompt records that the shield has no level shifter, so the first LED sees 3.3 V levels.
- **Shield jumpers:** JP2 (power selection) is closed by default, so the LEDs draw power from the MKR 5 V rail. Cut it only when an external 5 V supply is fed to JP1, and keep a common ground.
- **Brightness:** the 84 LEDs can draw a high current at full brightness; keep the global brightness low when powered from USB only.

**FPGA usage:** LUT4 39 % (3624 of 9400), registers 18 %, block RAM 79 % (38 of 48), 1 of 2 PLLs. At most 10 block RAMs remain.

**Documents:** `prompt_MKR_RGB.md` (recreates the project), `MachXO4C_ARDRGB_Report.pdf`.

## 3. Project 2: VICII Companion Chip (MachXO4C_ARD_COMPANION)

<img src="../../images/ram-io.png" alt="RAMio game on the DVI monitor" width="400">

*The RAMio game running on a monitor, with graphics from the FPGA and the game logic on the Arduino MKR1000.*

The MKR1000 sends commands and data over SPI, and the FPGA produces a DVI picture on its own, in the style of the Commodore VIC-II and extended for a modern monitor. The design version is 0x27 (status of 20 December 2026).

| Item | Value |
|---|---|
| Design type | RISC-V (passive CPU) plus two custom IP blocks and video RAM |
| External hardware | Arduino MKR1000, Adafruit RP2350 HSTX-to-DVI adapter, HDMI monitor |
| Interface | Arduino MKR header (SPI) and CSI connector J7 (DVI) |
| Python result reader | No |
| Custom IP cores | `mkr_spi` 1.0.0 (SPI gateway), `vic` 2.0.0 (video controller) |
| Clocks | 12 MHz board clock; PLL gives 27 MHz (system and pixel) and 135 MHz (TMDS serializer) |
| Console | FTDI UART, 115200 baud, 8N1 |

**Architecture**

- **`mkr_spi`:** an SPI target (mode 0, 12 MHz) with DMA. The MKR reads and writes all video memory and registers without the CPU. The block also holds system registers, a mailbox to the CPU and the control of the MKR RESET# line.
- **`vic`:** the video controller with registers, four colour tables (CLUTs of 16 x 24 bit), eight sprites and three DVI 8b/10b encoders with a 10:1 serializer.
- **Video RAM:** five true dual-port RAM blocks (bitmap 32 KB, screen 1 KB, colour 1 KB, font 2 KB, sprites 2 KB). Port A belongs to the video controller and port B to the SPI gateway.
- **CPU:** a passive RISC-V (8 KB memory) that releases the MKR reset, sets the CPU-ready flag and provides a UART test console.
- **Structure:** the SPI gateway is separate from the video controller, so a second block (for example a sound chip) can be added on the same SPI link.

**Video features**

- DVI 640 x 480 at 59.94 Hz (27 MHz pixel clock), with a 320 x 200 window (2 x 2 pixels) and a border.
- Modes: 4-bit bitmap 320 x 200, text 40 x 25 or 40 x 20, text over bitmap, and 640 x 400 mono.
- Eight sprites of 24 x 21 pixels at 4 bits per pixel, with expansion, priority, collisions, mono mode and relative (scroll-following) mode.
- Hardware scrolling (offset, fine scroll and automatic scroll) with wrap-around.

**MKR connection**

| Signal | FPGA ball | MKR pin | Note |
|---|---|---|---|
| `mkr_sck_i` | E10 | D9 | SPI clock |
| `mkr_mosi_i` | A8 | D8 | SPI data to the FPGA |
| `mkr_miso_o` | F10 | D10 | SPI data to the MKR, high-Z while CS is high |
| `mkr_cs_n_i` | F8 | D4 | Chip select |
| `mkr_irq_n_o` | B9 | D5 | Interrupt, active low |
| `mkr_rst_n_o` | E9 | RESET | Open drain |

**DVI connection:** the TMDS pairs leave through the CSI connector J7 to the Adafruit adapter, as in the DVI projects of this workspace. Clock T7 and R8; data M6 and L8, R7 and P7, P8 and T8.

**Safety notes**

- **MKR reset:** the RESET# pin is open drain. Drive it low or release it, never drive it high.
- **Cable:** J7 pin n goes to adapter CN1 pin 23 - n. A reversed cable shorts 3.3 V to ground, so check continuity before power-up.
- **CSI low-power pins:** the ten bank 3 pins are input only and must never be driven.
- **DIP switch:** switch 1 set to ON bypasses the MKR reset control.

**MKR software (in the archive, folder `mkr`):** the Arduino library `XO4Vic`, which gives a sketch one object with all video functions, seven test sketches (`sketchTest1` onward) and the RAMio game with scrolling levels, sprites, enemies, score and a help page. The game updates are synchronised to the 60 Hz frame.

**Results (project summary of 20 December 2026)**

- Timing is met, and the design is stored in flash and starts at power-up.
- About 63 % of the LUT4 and 47 of 48 memory blocks are used.
- The library is used unchanged by all seven sketches.

**Documents**

| File | Content |
|---|---|
| `VICII_Project_Summary.pdf` | Project summary with block diagram |
| `VICII_V27_Spec.pdf` | Hardware specification: architecture, custom IP blocks, all registers |
| `Arduino_XO4VicII_Library.pdf` | Library specification: all functions by group |
| `XO4_VicII_prompt.md` | Prompt that rebuilds the companion-chip hardware |

## 4. Folder overview

| Path | Content |
|---|---|
| `Projects/MachXO4C_ARDRGB.zip` | Project 1: SoC, firmware, custom IP, constraints, scripts, documents |
| `Projects/MachXO4C_ARD_COMPANION.zip` | Project 2: custom IP (`mkr_spi`, `vic`), SoC, simulation, MKR sketches and library, documents |
| `prompt_MKR_RGB.md`, `MachXO4C_ARDRGB_Report.pdf` | Prompt and report of project 1 |
| `XO4_VicII_prompt.md`, `VICII_Project_Summary.pdf`, `VICII_V27_Spec.pdf`, `Arduino_XO4VicII_Library.pdf` | Prompt, summary, specification and library description of project 2 |

## 5. Notes

- **Programming:** SRAM for tests, flash only on explicit request. Programming always requires approval before the board is touched.
- **Trademarks and artwork:** "Commodore", "VIC-II" and "Arduino" are used only to describe compatibility. The game picture shows artwork in the style of a well-known commercial game; check the rights before redistributing the picture or the game graphics.
- No internal policy number applies to this document and none was supplied.
