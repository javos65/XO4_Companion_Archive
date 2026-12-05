# Prompt: MachXO4 Companion Board, RISC-V SoC with Grove E-Ink Tilt Display

Use this file as the project definition and as the starting prompt for a new AI-assisted session. It states the goal, the hardware, the architecture, the rules of the toolchain flow and the current status.

## 1. Goal

- Build a Propel RISC-V SoC on the MachXO4 Companion board (LFMXO4-110HC-6BBG256I).
- Read the tilt of the on-board FXLS8971 accelerometer over I2C.
- Show the result on the Seeed Grove triple colour 1.54 inch e-ink display (152 x 152 pixels, black, red, white) over a UART at 230400 baud 8N1.
- Refresh the screen every 4 minutes (start to start). The display needs at least 3 minutes between frames.

## 2. Screen content (top to bottom)

- MachXO4 logo (black), then the tagline THE EVERYWHERE FPGA (black).
- X tilt and Y tilt in degrees, 1 decimal, red, large font.
- X and Y acceleration in mG (black).
- Refresh counter "COUNT n", small 3x5 font, left aligned.
- Vertical gaps in pixel lines: top 6, logo to tagline 4, tagline to X 15, X to Y 4, Y to X mG 15, X mG to Y mG 3, Y mG to count 15.
- All values are dynamic text. Before streaming, the driver verifies that no two blocks collide or leave the panel.

## 3. Hardware and pins

| Signal | Pin | Function |
|---|---|---|
| clk12_i | T9 | 12 MHz clock |
| rstn_i | D10 | Reset button, active low |
| uart_rxd_i / uart_txd_o | B11 / A12 | Console, FTDI channel B, 115200 8N1 (COM13) |
| led_io[3:0] | G14, E14, G15, G13 | Four LEDs |
| acc_scl_io / acc_sda_io | B13 / A14 | I2C to FXLS8971 (address 0x18, 100 kHz) |
| acc_gpio_io[3:0] | A11, C11, B7, B12 | Accelerometer control (SA0, WAKE_UP, others) |
| eink_tx_o / eink_rx_i | F16 / F12 | Grove J11 display UART, 230400 8N1 |

All I/O is LVCMOS33.

## 4. SoC architecture

- CPU: Lattice RISC-V SM, rv32i, timer, PIC, debug.
- Memory: system0, 32 KB EBR, initialised from the firmware .mem file.
- Clocks: PLL from 12 MHz; CLKOP 24 MHz (CPU, AHB), CLKOS 12 MHz (APB).
- PLL settings that must be re-applied in every pass 2: divider mode, M 1, feedback 2, fractional off, CLKOP divider 20, CLKOS divider 40.
- Peripherals (APB): uart0 0x4000_0000 (console), gpio0 0x4000_1000 (LEDs), gpio1 0x4000_2000 (accelerometer pins), fxls0 0x4000_3000 (custom I2C master), uart1 0x4000_4000 (custom eink_uart).

## 5. Custom IP: eink_uart (version 1.0.0)

- APB slave, polled, 8N1, 16 word TX FIFO and 16 word RX FIFO, loopback mode.
- Baud: 16x tick from a phase accumulator, BAUD_INC = round(baud x 16 x 65536 / pclk).
- A full RX FIFO drops the new character (keeps the oldest 16) and sets a sticky overrun flag.
- Registers: 0x00 ID (0x55415446), 0x04 DATA (bit 8 valid, bit 9 frame error on read), 0x08 STATUS, 0x0C CONTROL (bit 0 clear RX, bit 1 clear TX, bit 2 clear flags, bit 3 loopback), 0x10 BAUD.
- Package: C:\Users\jvos\PropelIPLocal\JVos_ip_eink_uart_1.0.0 (RTL, testbench, metadata, bus and memory map XML, driver, doc with introduction.html and EULA). Project copy under tilt\ip.

## 6. BSP package: eink_uart

- One package holds the UART driver and the display driver, in fw_src\src\bsp\driver\eink_uart.
- eink_uart.h/.c: init, set_baud, putc, getc, tx_ready, rx_count, status, flush_rx, flush_tx, clear_flags, set_loopback.
- eink154.h/.c: screen structure, check, update, block test, handshake, text drawing, status strings, statistics. Receives pointers to the UART instance and the machine timer, like the other BSP drivers (I2C, EFB, SPI).
- Fonts: eink_font3x5, font_1bpp_5x7.
- The application (main.c) owns the screen structure, the text blocks and the measurement loop.

## 7. Display protocol

- Send 'a' (0x61), wait for 'b'. The display then repeats the text "UART_recv_func()"; only 'b' is checked and the rest is drained.
- Send two planes of 2888 bytes (black, then red), each in chunks of 76 bytes with an 80 ms pause. A bit value of 0 is ink; red overrides black.
- The panel refreshes for about 15 seconds. Enforce at least 3 minutes between frames with the 64-bit machine timer.
- Do not read the display UART while waiting for the next cycle.

## 8. Application behaviour

- EINK_MODE 1: tilt screen loop. EINK_MODE 0: block test (keep this function).
- LED 1 (gpio0 line 0): heart beat, toggles every 500 ms.
- LED 2 (gpio0 line 1): toggles every 200 ms while the display is being programmed.
- Time base from the machine timer without 64-bit division (the core has no divider).
- Firmware memory is nearly full: binary 28128 bytes of 32768. Keep new code small.

## 9. Folder layout

- fw_src: firmware source of truth (copied into the Propel project fw).
- tilt\fw: Propel firmware project. tilt\soc\soc: SoC and Radiant project (soc.sbx, soc.rdf, impl_1).
- tilt\ip and PropelIPLocal: custom IP package.
- tilt\release: one folder per programmed version (latest v22_eink_uart_ip).
- tilt\scripts: power_calc.tcl and helper scripts. doc: documents and the report builder (doc\report).

## 10. Flow rules (mandatory)

- Always program the internal Flash, not SRAM, unless told otherwise.
- Always ask before programming. Always ask before building, and explain what is built. Editing source files needs no approval.
- Two-pass Propel flow: compile firmware, bin2mem to fw.mem, open soc.sbx, configure the PLL and add the firmware in the same step, execute, check that the memory initialisation was applied, run the Radiant build, validate timing, then release and program.
- Use the connector tools (lattice-prompt, lattice-radiant-mcp) and blocking calls. Do not open console windows. Use PowerShell only when no connector can do the job, in one combined call.
- The flash content runs only after a full power cycle.
- Do not guess display results; ask the user. Do not monitor the serial port unless asked.
- Power estimate: run tilt\scripts\power_calc.tcl with pnmainc; it loads the routed .udb with des_read_udb before pwc_new_project.

## 11. Current status and results

- Working on hardware (confirmed by the user).
- Usage: 3779 LUTs (40.2 percent), 1739 registers (18.5 percent), 36 EBR blocks, 1 PLL.
- Estimated power: 155.3 mW total (85.5 static, 69.8 dynamic), junction 27.2 C, default activity factors.
- Deliverables: IP package, BSP package, firmware, release v22, power note (tilt\doc\power_and_utilization.md), project report (doc\report\XO4_EINK_Project_Report.docx).

## 12. Open points

- Nothing is committed to https://github.com/javos65/XO4_Companion_Archive yet.
- Old release folders v1 to v19 can be removed.
- Little spare firmware memory.

## 13. References

- Project archive: https://github.com/javos65/XO4_Companion_Archive/tree/main
- Display wiki: https://wiki.seeedstudio.com/Grove-Triple_Color_E-Ink_Display_1_54/

## 14. Response rules for the assistant

- Answer formally, in the language of the user, with headings and bullet points, without emojis.
- Include no personal data. Cite an internal policy number when referring to company policy; none applies to this project.
- Refer pricing questions to the sales team.
