# MachXO4C DVI Projects: DVI Driver, Monochrome Monitor and BASIC Interpreter


<img src="../../images/CSI_DVI_Board.jpg" alt="MKR" width="400"><img src="../../images/CSI_DVI_Picture.jpg" alt="Mono" width="400"><img src="../../images/CSI_DVI_C64BASIC.jpg" alt="Basic" width="400"> 

## 1. Introduction

The three projects send DVI video from the Lattice MachXO4 Companion Board Rev A (device LFMXO4-110HC-6BBG256I, speed grade 6, industrial) to an HDMI monitor through the camera (CSI) connector J7. An Adafruit RP2350 22-pin FPC HSTX-to-DVI adapter converts the TMDS signals; it is passive (220 ohm series resistors, charge pump for the 5 V pin, DDC level shifters).

The projects build on each other:

| Stage | Folder | Summary |
|---|---|---|
| 1 | `MachXO4C_CSI_DVI` | DVI driver: RTL-only test pattern and the reusable `dvi_tx` IP |
| 2 | `MachXO4C_CSI_DVI_Mono1` | Monochrome text monitor: RISC-V SoC with the custom `DVI_Mon1` IP |
| 3 | `MachXO4C_DVI_BASIC` | Integer BASIC V2 interpreter on the same text monitor (`DVI_Mon1` 1.1.0) |

All three were built with the Lattice Prompt approach. Each folder holds a prompt or report that can be used to recreate it. Common characteristics:

- **Toolchain:** Lattice Radiant 2026.1.1 (all); Lattice Propel 2026.1.1 (stages 2 and 3).
- **Clock and reset:** 12 MHz board clock (T9), reset button SW2 (D10).
- **Video output:** 640 x 480 at 60 Hz (25.2 MHz pixel clock, 126 MHz serial clock) as the base mode.
- **Programming:** always requires explicit approval before the board is touched.

## 2. Connection and safety (all projects)

- **Cable:** J7 pin n connects to adapter CN1 pin 23-n. The cable must connect J7-1 (3.3 V) to CN1-22 (3.3 V). A reversed cable shorts 3.3 V to ground, so check continuity before applying power.
- **TMDS pins (bank 2, 3.3 V, pseudo-differential LVCMOS33):** clock T7 and R8; data 0 (blue and syncs) M6 and L8; data 1 (green) R7 and P7; data 2 (red) P8 and T8. Each pin has its own DDR output cell. LVDS must not be used.
- **Bank 3 pins:** the ten CSI low-power pins are input only and must never be driven, because VCCIO3 is fixed at 1.2 V.
- **Pin source:** the board schematic. The mapping spreadsheet has errors in its CSI section.
- **Rate limit:** the DDR output cell limits the serial clock to 150 MHz, so the pixel clock must stay at or below 30 MHz.

## 3. Overview

| Item | CSI_DVI (DVI driver) | CSI_DVI_Mono1 (monochrome monitor) | DVI_BASIC (BASIC interpreter) |
|---|---|---|---|
| Function | Test pattern to DVI; reusable DVI transmitter IP | Text terminal on DVI, UART echo, demo screen | Commodore-style integer BASIC V2 on DVI, serial terminal as keyboard |
| Design type | RTL only | RISC-V (Propel, RISC-V nano) | RISC-V (Propel, RISC-V nano, rv32ic) |
| External hardware | Yes: DVI adapter and HDMI monitor | Yes: DVI adapter and HDMI monitor | Yes: DVI adapter and HDMI monitor |
| Interface | CSI connector J7 | CSI connector J7 | CSI connector J7 |
| Python result reader | No | No | No |
| Custom IP cores | `dvi_tx` 1.0.0 | `DVI_Mon1` 1.0.0 | `DVI_Mon1` 1.1.0, `ahbl_ram` 1.0.0, `IS25LP064A_efb` 1.0.0 |
| Screen | 640 x 480 or 1280 x 720 at 30 Hz (pattern) | 80x60, 40x30 or 90x60 characters (selectable) | 70 x 50 characters with border, C64 font |
| CPU clock | none | 24 MHz | 48 MHz |
| Memory | block RAM for video only | 16 KB system memory | 32 KB system memory plus 8 KB AHB-Lite RAM |
| Console | UART monitor, 115200 baud | UART, 115200 baud | UART, 115200 baud (keyboard) |

## 4. Stage 1: MachXO4C_CSI_DVI (DVI driver)

- **Video modes and bitstreams:** `direct_640x480p60_pattern_v2` (direct RTL pattern), `dvi_tx_ip_480p60_axis_rgb666` (pattern over AXI4-Stream through the IP) and `dvi_tx_ip_720p30_axis_rgb888` (1280 x 720 at 30 Hz, outside the DVI specification).
- **`dvi_tx` IP:** a configuration wizard for input interface (AXI4-Stream or parallel), pixel format (RGB888 or RGB666), video mode and FIFO depth (512, 1024 or 2048). Each instance needs about 530 LUT4, 268 registers and 2 block RAMs.
- **Verification:** four generated IP instances with a synthesis check, a full-chip testbench and a 2 x 2 IP testbench with a TMDS decoder on the pins.
- **LEDs:** LED1 shows PLL lock, LED2 shows hot-plug detect.
- **Documents:** `doc/prompt_CSI_DVI.md`, `doc/PLAN_DVI_over_CSI.md`, `ip_src/dvi_tx/README.md`; a detailed README is in the project folder.

## 5. Stage 2: MachXO4C_CSI_DVI_Mono1 (monochrome monitor)

- **`DVI_Mon1` IP:** an APB text monitor at 0x10000800 with a character engine, block RAM frame buffer, font ROM and TMDS serializer. Registers include ID (0x44564D31), status, control, cursor, command, colour (RGB565) and a transmit buffer of up to 80 characters.
- **Options:** screen size (80x60, 40x30, 90x60), font (standard 5 x 7 or C64 style) and text and background colour (green, amber, white, red, blue, light blue, black). The 90x60 mode uses 720 x 480 at 60 Hz with a 27 MHz pixel clock.
- **Firmware demo:** a banner and information lines, then a message every 5 seconds. Every character received on the UART is also printed on the screen. The time base is vertical blanking (60 frames per second).
- **C64 font:** it comes from a user-supplied `font8x8_c64.h`. The user must confirm its licence before the project is distributed.
- **Documents:** `doc/Regeneration_Prompt.md`, project report (html, pdf); a detailed README is in the project folder.

## 6. Stage 3: MachXO4C_DVI_BASIC (BASIC interpreter)

- **System:** a home-computer style system in one FPGA. A RISC-V nano CPU (48 MHz) runs an integer BASIC V2 interpreter modelled on Commodore 64 BASIC, with 32-bit integers instead of floating point. The interpreter is a separate package in `XO4_SW/src/basic`; its only board-specific file is `basic_port_xo4.c`.
- **Screen:** `DVI_Mon1` 1.1.0 with a 70 x 50 character area, C64 font and a border. Default colours are light blue text on blue.
- **Memory:** 40 KB in total. The 32 KB system memory holds the firmware and the start of the BASIC area; an 8 KB custom AHB-Lite RAM at 0x8000 extends it.
- **Language:** statements such as PRINT, IF, GOTO, GOSUB, FOR, DIM, DATA, INPUT, GET, DEF FN and POKE; string functions; RND and TI. SIN, COS, LOG and similar are not available (integer BASIC) and give an error.
- **Extra commands:** CLS, COLOR text[,background[,border]] (C64 colours 0 to 15), DIR and SCRATCH.
- **Disk drive 8:** the top 1 MB of the on-board 8 MB serial flash acts as a disk for SAVE, LOAD, VERIFY and the command channel, through the custom `IS25LP064A_efb` IP. Erase and write operations act on that flash area; check what the flash holds before use.
- **Example:** `programs/primes666.bas` prints the first 66 primes from 666 in a table.
- **Status (project report, 8 December 2026):** timing met at all corners; checked on the board from SRAM and from flash after a power reset. The three-argument COLOR and the prime table were confirmed on the board. The flash image holds the build before the three-argument COLOR; the programming file is ready for the new `.jed` (checksum 0xE367).
- **Documents:** `doc/MachXO4C_DVI_BASIC_Project_Report.html` and `.docx`.

## 7. FPGA usage (FPGA only)

Sources: the Radiant map and timing reports in each project folder (stage 1: 5 Dec 2026; stage 2: 7 Dec 2026; stage 3: 8 Dec 2026).

| Resource | CSI_DVI | CSI_DVI_Mono1 | DVI_BASIC |
|---|---|---|---|
| LUT4 | 2634 of 9400 (28 %) | 3440 of 9400 (37 %) | 4307 of 9400 (46 %) |
| Registers | 621 of 10015 (6 %) | 1591 of 10015 (16 %) | 2060 of 10015 (21 %) |
| Block RAM (EBR) | 3 of 48 (6 %) | 23 of 48 (48 %) | 45 of 48 (94 %) |
| PLL | 1 of 2 | 2 of 2 | 2 of 2 |
| Timing | Met, 0 failing endpoints | Met, 0 failing endpoints | Met, 0 failing endpoints |

- **Power:** no power estimate was found in any of the three projects, so none is stated.
- **Stage 1 basis:** the figures belong to the 480p60 RGB666 AXI4-Stream build, matched by time stamp.
- **Stage 2 basis:** the figures match the 90x60 option with 16 KB memory recorded in the prompt.
- **Stage 3 headroom:** only 3 block RAMs remain free (the project report says this limits further memory growth), and both PLLs are used.

## 8. Notes and limits

- **Existing README in stage 3:** the file `MachXO4C_DVI_BASIC/doc/README.md` describes the stage 2 project (DVI_Mon1 monitor), not the BASIC interpreter. It should be replaced or corrected.
- **Monitor compatibility:** the 1280 x 720 at 30 Hz mode of stage 1 is outside the DVI specification and some monitors may not accept it.
- **Sources:** only the prompts, READMEs, build reports and the stage 3 project report were read. The stage 1 and stage 2 project reports were not opened.
- No internal policy number applies to this document and none was supplied.
