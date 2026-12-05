# MachXO4C_CSI_DVI: DVI Video Output Through the CSI Connector

<img src="../../images/CSI_DVI_Board.jpg" alt="MKR" width="400"><img src="../../images/CSI_DVI_Picture.jpg" alt="MKR" width="400"> 

## 1. Introduction

This project sends DVI video from the MachXO4 FPGA (device LFMXO4-110HC-6BBG256I, speed grade 6, industrial) on the Lattice MachXO4 Companion Board Rev A to an HDMI monitor. The TMDS signals leave the board through the camera (CSI) connector J7. An Adafruit RP2350 22-pin FPC HSTX-to-DVI adapter turns them into an HDMI signal.

The adapter is passive: 220 ohm series resistors on the eight TMDS lines, a charge pump for the 5 V pin, DDC level shifters and a divider for hot-plug detect. The monitor termination (50 ohm to 3.3 V) sets the TMDS swing, as with the RP2350 HSTX peripheral that the design copies.

The project was built with the Lattice Prompt approach, and `doc/prompt_CSI_DVI.md` can be used to rebuild it from scratch. It differs from the other projects: it is RTL only, uses Lattice Radiant 2026.1.1 (no Propel), and delivers a reusable DVI transmitter IP.

## 2. Project facts

| Item | Value |
|---|---|
| Design type | RTL only (Radiant) |
| External hardware | Yes: Adafruit RP2350 22-pin FPC HSTX-to-DVI adapter and an HDMI monitor |
| Interface | CSI connector J7 (22-pin, 0.5 mm FPC) to adapter CN1 |
| Python result reader | No (helper scripts only: `scripts/png2mem.py`) |
| Reusable IP | `dvi_tx` 1.0.0 (`ipk/dvi_tx_1.0.0.ipk`), with a configuration wizard |
| Clock | 12 MHz board clock (T9) through a PLL |
| Console | FTDI channel B UART, 115200 baud, 8N1 (B11 and A12) |
| Tools | Lattice Radiant 2026.1.1 with the bundled Questa for simulation |

## 3. Connection and safety

- **Cable:** J7 pin n connects to adapter CN1 pin 23-n. The cable must connect J7-1 (3.3 V) to CN1-22 (3.3 V). A reversed cable shorts 3.3 V to ground, so check continuity before applying power.
- **TMDS pins (bank 2, 3.3 V):** clock T7 and R8; data 0 (blue and syncs) M6 and L8; data 1 (green) R7 and P7; data 2 (red) P8 and T8. Each pin pair is pseudo-differential LVCMOS33 (drive 12, fast slew), with a separate DDR output for P and N so both stay cycle-matched. LVDS must not be used.
- **Other signals:** hot-plug detect on N3 (bank 3, LVCMOS12), UART on B11 and A12, reset button SW2 on D10, LEDs on G14, E14, G15 and G13 (LED1 PLL lock, LED2 hot-plug detect).
- **Bank 3 warning:** each CSI TMDS net is also tied through 49.9 ohm to a bank 3 pin, and VCCIO3 is fixed at 1.2 V. These ten pins are declared as inputs only (LVCMOS12, no pull, clamp off) and must never be driven.
- **Pin map source:** the schematic (sheet 6). `XO4_Companion_Mapping.xlsx` has errors in its CSI section (data 2 is P8 and T8, not M6 and L8).
- **Lane rate limit:** bank 2 pins support only a generic DDR output at up to 300 Mbps.

## 4. Video modes and bitstreams

| Bitstream (`bitstreams`) | Mode | Content |
|---|---|---|
| `direct_640x480p60_pattern_v2` | 640 x 480 at 60 Hz | Direct RTL test pattern (first working version) |
| `dvi_tx_ip_480p60_axis_rgb666` | 640 x 480 at 60 Hz | Pattern over AXI4-Stream (RGB666) through the `dvi_tx` IP |
| `dvi_tx_ip_720p30_axis_rgb888` | 1280 x 720 at 30 Hz | Pattern over AXI4-Stream (RGB888); outside the DVI specification |

Each bitstream is supplied as `.bit` and `.jed`. The older variants are kept in `archive`.

## 5. The `dvi_tx` IP

| Wizard setting | Options |
|---|---|
| Input interface | AXI4-Stream, parallel |
| Pixel format | RGB888, RGB666 |
| Output video mode | 640 x 480p60, 1280 x 720p30 (warning shown) |
| AXI4-Stream FIFO depth | 512, 1024, 2048 |

- **Size:** about 530 LUT4, 268 registers and 2 block RAMs per instance (from `ip_src/dvi_tx/README.md`).
- **Install:** Radiant IP Catalog, Install a User IP, select `ipk/dvi_tx_1.0.0.ipk`. The package build command is in `ip_src/dvi_tx/README.md`.
- **Verification:** `ip_test` holds four generated instances (RGB888 and RGB666, 480p and 720p) with a synthesis check, and `sim` holds a full-chip testbench and a 2 x 2 IP testbench with a TMDS decoder on the pins.

## 6. FPGA usage (latest build)

Source: the Radiant map and timing reports `radiant/impl_1/dvi_top_impl_1.mrp` and `.twr` of 5 December 2026 (22:31), which belong to the 480p60 RGB666 AXI4-Stream bitstream.

| Resource | Used | Fill |
|---|---|---|
| LUT4 | 2634 of 9400 | 28 % |
| Registers | 621 of 10015 | 6 % |
| Block RAM (EBR) | 3 of 48 | 6 % |
| PLL | 1 of 2 | 50 % |
| Timing | Setup met at both speed-grade-6 corners (0 failing endpoints) | |

- **Power:** no power estimate was found in the project documents, so none is stated.
- **720p30 usage:** not read; it may differ from the figures above.

## 7. Folder overview

| Path | Content |
|---|---|
| `rtl` | Top level `dvi_top.v`, `dvi_tx.v`, TMDS encoder and serializer, video timing, test patterns, UART monitor |
| `radiant` | Radiant project, builds and programming files |
| `constraints` | Pins (`dvi_top.pdc`), SRAM and flash programming files |
| `ip`, `ip_src`, `ipk` | Generated IP, IP source and packages |
| `ip_test`, `sim` | IP instances, synthesis check and testbenches |
| `bitstreams`, `archive` | Verified bitstreams and earlier variants |
| `scripts` | Project creation and helper scripts |
| `doc` | Prompt, plan (`PLAN_DVI_over_CSI.md`), HSTX notes, adapter and data sheets, schematics |

## 8. Notes

- **Programming:** SRAM with `program_sram.xcf`, flash only on explicit request with `program_flash.xcf`. Programming always requires approval before the board is touched.
- **Monitor compatibility:** the 720p30 mode is outside the DVI specification, so some monitors may not accept it.
- No internal policy number applies to this document and none was supplied.
