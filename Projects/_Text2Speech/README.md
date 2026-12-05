# MachXO4C TTS Projects: Text-to-Speech on the MachXO4 Companion Board

<img src="../../images/TTS_FFT.jpg" alt="tts" width="400">

## 1. Introduction

The two projects speak text with a hardware text-to-speech engine, the custom IP block `tts_apb` 2.0.0, inside a RISC-V SoC (Propel, `riscv_sm`) on the Lattice MachXO4 Companion Board Rev A (device LFMXO4-110HC-6BBG256I, speed grade 6, industrial). The speech is a 10-bit PWM signal (32 kHz carrier, 16 kHz audio) that drives a speaker. Text is entered over the FTDI UART.

- **MachXO4C_TTS:** the basic speech project.
- **MachXO4C_TTS_FFT:** the TTS project extended with an FFT spectrum on the LED shield, tilt-controlled phrases and a logo.

Both were built with the Lattice Prompt approach. `MachXO4C_TTS/doc/MachXO4_TTS_Prompt_2026_1.md` describes how the project can be recreated, and both folders keep their verified builds as releases `C_v1.0`, `C_v1.1` and `C_v1.2`.

Common characteristics:

- **Toolchain:** Lattice Propel 2026.1.1, Lattice Radiant 2026.1.1 (LSE synthesis), Questa 2026.1.1 for simulation.
- **Clocks:** 12 MHz board clock (T9) through the PLL: 24 MHz for the speech engine and FFT core (`clkop`), 12 MHz for the CPU and bus (`clkos`).
- **Console:** FTDI channel B UART (B11 and A12); reset button SW2 on D10; four LEDs on G14, E14, G15 and G13.
- **I/O:** LVCMOS33.

## 2. Overview

| Item | MachXO4C_TTS | MachXO4C_TTS_FFT |
|---|---|---|
| Function | Text-to-speech with PWM audio output | Speech with FFT spectrum on LEDs, tilt phrases and logo |
| Design type | RISC-V | RISC-V |
| External hardware | Yes: Adafruit speaker shield | Yes: Arduino MKR RGB Shield and Adafruit speaker shield |
| Interface | Arduino MKR | Arduino MKR, PMOD |
| Speaker output | E6 (ARD_6, Arduino header) | H12 (Pmod pin 0) and R9 (ARD_AREF, same signal) |
| LED matrix | No | Yes: MKR RGB Shield on J23 (data D14, clock D7) |
| Accelerometer | No | Yes: on-board FXLS8971CF (tilt) |
| Custom IP cores | `tts_apb` 2.0.0 | `tts_apb` 2.0.0, `pwm_fft` 1.2.0, `mkr_rgb_spi` 1.0.0, `fxls8971_i2c` 1.0.0 |
| Python result reader | No | No (`tools/uart_monitor.ps1` logs the UART) |
| System memory | 8 KB | 8 KB (7704 bytes used) |

## 3. Speech engine `tts_apb` 2.0.0

- **Two clocks:** PCLK for the APB register file (any frequency) and TTS_CLK (24 MHz) for the synthesizer. The audio timing comes from TTS_CLK: the engine needs about 920 of the 1500 clocks available per 16 kHz sample, so it cannot run at 12 MHz.
- **Clock crossing:** an 8-entry asynchronous command FIFO carries writes to the engine, and a snapshot returns the status.
- **Registers:** ID (0x54545302), CTRL (START, CLEAR), STATUS (BUSY, READY, DONE, PLAY, DROP, line length) and DATA (one character).
- **Use:** the firmware writes text characters to DATA, then sets START; the engine speaks the completed line.

## 4. FPGA usage and power (FPGA only)

Usage is from the Radiant map reports. Power is the Radiant Power Calculator estimate on the routed design.

| Item | MachXO4C_TTS (release C_v1.2) | MachXO4C_TTS_FFT (24 Nov 2026 rebuild) |
|---|---|---|
| LUT4 | 5981 of 9400 (64 %) | 8065 of 9400 (86 %) |
| Registers | 2065 (22 %) | 3314 (35 %) |
| Block RAM (EBR) | 36 of 48 (75 %) | 46 of 48 (96 %) |
| PLL | 1 of 2 | 1 of 2 |
| Timing | Not read for this document | Met in all corners, 0 failing endpoints |
| Power, typical | 134 mW | about 165 mW (Radiant default activity) |
| Power range | Not given | 128.5 mW (10 % activity) to 191.2 mW (25 % activity) |

- **TTS_FFT headroom:** only 2 block RAMs, about 1335 LUT4 and about 490 bytes of firmware memory remain. It is the tightest design of the workspace.
- **TTS block RAM:** 24 of the 36 blocks belong to `tts_apb` (ROMs, data RAM and line buffers).
- **Power basis:** estimates, not measurements. They exclude the speaker, the LED shield and the board.

## 5. Folder overview

Both folders share the same layout.

| Path | Content |
|---|---|
| `soc` | SoC (`tts_soc`) and creation script |
| `rtl` | Top level `tts_top.v` |
| `radiant` | Radiant project and build logs |
| `firmware/tts_fw` | Firmware |
| `custom_ip`, `ip` | Custom IP packages and sources |
| `constraints` | Pins (`tts_top.pdc`) and timing (`tts_timing.sdc`) |
| `release` | Verified builds C_v1.0 to C_v1.2 (bitstream, JEDEC, programming files, README, hashes) |
| `sim` | Simulation of the IP blocks |
| `report`, `doc` | Project reports, power notes, schematics, data sheets |

## 6. Notes

- **Speaker pin:** the TTS speaker moved from the HAT40 header (H12) to the Arduino header (E6) in release C_v1.2, and TTS_FFT moved it back to the Pmod header. Check the pin file of the folder you use.
- **Bank 2 supply (TTS_FFT):** the R9 output (ARD_AREF) needs jumper J20 at pins 2-3 (3.3 V, default).
- **Programming:** each release folder has a programming script that performs a dry run by default. Programming always requires approval before the board is touched.
- No internal policy number applies to this document and none was supplied.
