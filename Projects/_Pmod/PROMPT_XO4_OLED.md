# Project prompt: MachXO4 Companion board, RISC-V SoC with a 4-wire SPI SSD1306 OLED

Use the MachXO4 Companion evaluation board (LFMXO4-110HC-6BBG256I). The `doc/` folder holds the board
schematic and outline (`LFMXO4-110-COMPANION REVA_*.pdf`), the IO mapping spreadsheet
(`XO4_Companion_Mapping.xlsx`) and the Digilent Pmod OLED material (`PmodOled_Digilent/`: reference manual,
schematic `pmodoled_sch.pdf`, `SSD1306.pdf`, `UG-2832HSWEG04.pdf`). Read these documents first and take
every pin and every electrical fact from them, not from memory.

Build a Propel SoC with a RISC-V SM CPU, a UART on the FTDI channel, four LEDs on GPIO and a custom APB
peripheral that drives a Digilent Pmod OLED (SSD1306, 128 x 32) over 4-wire SPI. Write the custom IP,
package it as an `.ipk`, write the BSP driver set and the main program, load the firmware into the system
memory, run the Radiant flow, check every error and program the board.

## 1. Board connections

| Signal | FPGA pin | Notes |
|---|---|---|
| Clock 12 MHz (F_12MHz) | T9 | from the FTDI crystal, jumper JP2 closed |
| Reset (push button PB1, SW2) | D10 | active low, pull-up |
| UART RX (FPGA input) | B11 | net F_UART_TX = FTDI TX, FTDI channel B, jumpers J2/J3 on UART |
| UART TX (FPGA output) | A12 | net F_UART_RX = FTDI RX |
| LED1..LED4 | G14, E14, G15, G13 | active high |
| OLED CS# | H12 | PMOD J14 pin 1 |
| OLED SDIN | H11 | PMOD J14 pin 2 |
| OLED SCLK | E16 | PMOD J14 pin 4 |
| OLED D/C# | G11 | PMOD J14 pin 7 |
| OLED RES# | G12 | PMOD J14 pin 8 |
| OLED VBATC | F14 | PMOD J14 pin 9, active-low switch for the display supply |
| OLED VDDC | F15 | PMOD J14 pin 10, active-low switch for the logic supply |
| JTAG TCK, TMS, TDI, TDO | A7, B8, A6, C6 | dedicated pins, set only the I/O type, never lock a location |

- The UART net names are from the FTDI side, so FTDI TX goes to FPGA RX and FTDI RX to FPGA TX. FTDI channel B is the UART
  (COM13 on the development PC), channel A is JTAG.
- All pins use LVCMOS33.
- The Pmod OLED plugs straight into J14, so Pmod pin n is PMOD pin n. VBATC and VDDC drive P-channel switches with
  pull-ups: **driving the pin low turns the supply on**. Never tie them high.

## 2. Custom IP: `oled_4wire` 1.0.0

Create the IP in `custom_IP/oled_4wire` and install the `.ipk` into the Propel catalogue.

- **Function:** APB slave, written in VHDL-93, single clock domain (PCLK), zero wait states (PREADY = 1, PSLVERR = 0).
  Ports: `clk_i, rst_n_i`, APB (`PSEL, PENABLE, PADDR[7:0], PWRITE, PWDATA[31:0], PRDATA[31:0], PREADY, PSLVERR`),
  outputs `SCLK, SDIN, DC, CS, RES_N, VBATC_N, VDDC_N`.
- **Blocks:** register block, a 16 x 9 bit FIFO (D/C# and byte, counter-based flags, one driver per register, empty after
  reset) and an SPI shifter with a tick divider. SPI mode 0, MSB first. SCLK = PCLK / (2 x (CLKDIV + 1)). CS# is low only
  while a byte is shifted and is held one tick after the last bit.
- **Registers:**

| Offset | Name | Content |
|---|---|---|
| 0x00 | ID | 0x4F4C4401, read only |
| 0x04 | STATUS | [0] BUSY, [1] EMPTY, [2] FULL, [3] IDLE (empty and not busy), [4] OVERFLOW (write 1 to clear) |
| 0x08 | CONTROL | [7:0] CLKDIV (reset 1), [8] RES_N (reset 0), [9] VBATC_N (reset 1), [10] VDDC_N (reset 1); reset value 0x601 |
| 0x0C | DATA | [8] D/C# (1 = data), [7:0] byte; a write while FULL is dropped and sets OVERFLOW |

- **After reset the display is unpowered and held in reset.** The firmware switches the supplies on.
- **Package:** `metadata.xml` (vendor, library, name `oled_4wire`, version 1.0.0, LFMXO4 support), `bus_interface.xml` (APB),
  `memory_map.xml` with the real registers, `rtl/`, `driver/`, `doc/introduction.html` and `doc/EULA.txt`. Build the `.ipk`
  as a zip with forward-slash entries.
- **Documentation:** `introduction.html` describes the IP, the ports, the registers, the start-up sequence and **every
  driver function and constant** with an example. Keep it in step with the driver.
- **Verification:** a self-checking Questa testbench with an SPI slave model: ID, reset values, power-pin order, 40 words in
  order with D/C#, overflow flag and its clear, SCLK period. It must finish with zero errors before packaging.

## 3. Propel SoC

- **Clocks:** 12 MHz on T9 feeds `pll0` (lock output enabled). CLKOP = 24 MHz drives everything. CLKOS is not needed.
- **Reset:** `cpu0` reset input = `rstn_i AND pll lock` (equation glue logic). Distribute `cpu0/system_resetn_o` to all
  peripherals.
- **Blocks:**
  - `cpu0`: riscv_sm 1.9.0, PIC and timer on, two interrupts, JTAG debug enabled (it must not block normal operation)
  - `system0`: system memory, 32 KB EBR, AHB-Lite, two ports, initialised from the firmware `.mem`
  - `ahbl0` (1 master, 2 slaves), `ahbl2apb0`, `apb0` (3 slaves)
  - `uart0`: 24 MHz, 115200 baud, 8N1; `gpio0`: 4 lines, outputs; `oled_spi0_inst`: the new IP
- **Address map:** system0 0x00000000, uart0 0x10000000, gpio0 0x10000400, oled_spi0_inst 0x10000800.
- **Constraints:** a PDC with every pin above and its I/O type, `create_clock` on the 12 MHz input (the PLL outputs are
  derived), 10 MHz JTAG clocks declared asynchronous to the system clocks.
- **Gates:** Propel generate and DRC clean, Radiant timing met in all corners, no unconstrained clock nets.

## 4. BSP driver (`driver/ssd1306.c/.h`, `font_1bpp.c/.h`)

Keep the call names of the earlier SPI driver. Enable the driver with `SSD1306_DRIVER`; define only one OLED driver per
project (every driver defines `SPI_BASE`). Return 1 for success and 0 for timeout; every wait is bounded.

- **Register access:** `base_ssd1306, getbase_ssd1306, writeSPIMemory_ssd1306, readSPIMemory_ssd1306`.
- **Byte transfer:** `command_ssd1306, data_ssd1306, commandlist_ssd1306`. Poll STATUS FULL with a tight bounded loop,
  never with a millisecond delay per byte.
- **Graphics:** `oled_clear_ssd1306(pattern)`, `oled_setblock_ssd1306`, `oled_clearblock_ssd1306`,
  `oled_lattice_ssd1306(column, page, type, orientation)` with the Lattice logo (120 x 24 pixels, 360 bytes).
- **Power and reset:** `oled_reset_ssd1306` (VDD on, RES low 5 ms, release, 5 ms), `oled_vbat_ssd1306(on)` (100 ms wait),
  `oled_clkdiv_ssd1306`, `oled_flush_ssd1306`, `oled_stop_ssd1306`.
- **Start-up:** `oled_start_ssd1306(orientation)` = reset, `oled_init` list (display still off), orientation commands,
  flush, VBAT on and wait, display on, flush. The init list contains neither the orientation commands nor display on.
- **Display orientation:** `OLED_ORIENT_NORMAL` = segment re-map A1 + COM scan C8 (upright on this board);
  `OLED_ORIENT_UPSIDE_DOWN` = A0 + C0 (controller default, rotated by 180 degrees). `oled_orientation_ssd1306(orientation)`
  sends the pair; the COM scan acts at once, the segment re-map only on data written later, so redraw after a change.
- **Logo orientation:** `OLED_LOGO_NORMAL` draws the bitmap as stored, `OLED_LOGO_UPSIDE_DOWN` draws it rotated by 180
  degrees in the same window: send the 360 bytes in reverse order and reverse the bits of every byte. Verify the
  transform on the real bitmap data. Draw nothing if the logo does not fit.
- **Text:** `draw_text_ssd1306(text, font, col, page, color)` with the 6 x 8 font (one window per string when it fits),
  `draw_font_ssd1306`.

## 5. Firmware (Propel SDK project)

- **Startup:** initialise the UART terminal, print `XO4 boot: uart ok`, initialise the PIC and the LED GPIO, then
  `base_ssd1306()`, `oled_start_ssd1306(OLED_ORIENT_UPSIDE_DOWN)` (this demo starts upside down), clear the screen and draw
  the logo. Print `Started!` and `Hello RISC-V world!`.
- **Loop:** chase the LEDs, scroll the text ` XO4 Rules!` on page 3 across the screen without wrapping (the text is 77
  columns wide, so the start column never exceeds 48), wait 200 ms.
- **Includes:** `main.c` must include `uart.h` and `iob.h`; without them `printf()` prints nothing.
- **Delays:** `delay()` must be calibrated for the real system clock (24 MHz), not for the template default of 100 MHz.
- **Build:** `-march=rv32i` (no M extension), stdio routed to the UART (`LSCC_STDIO_UART_APB`), linker script for the 32 KB
  memory. Convert the image to a `.mem` file (32-bit little-endian words) and regenerate `system0` so the contents are
  embedded, then rebuild with Radiant.

## 6. Programming

- **SRAM test:** `pgrcmd.exe -infile` with a chain file, operation "Fast Configuration". The headless build does not write a
  chain file; copy a proven one from a sibling project and change only the file path.
- **Flash:** operation "Erase,Program,Verify" of the `.jed`. Update the JEDEC checksum in the chain file from the new `.jed`
  (the `C` field near the end of the file) after every build.
- **Success check:** the programmer log must contain `Operation: successful.` Read `programmer.log`, not only the exit code.
- **Serial check:** read COM13 at 115200 baud while programming. Expect the three start-up lines.

## 7. Reports

- **Resource usage:** percent fill of LUT4, registers, EBR, I/O, PLL and the other blocks from the Radiant map report.
- **Power:** run the Radiant Power Calculator from a Tcl script in batch mode (`pnmainc script.tcl`): `prj_open`,
  `des_read_udb` on the routed database, `pwc_new_project`, `pwc_set_freq` for the real clocks (24 MHz system clock, JTAG
  clock 0), `pwc_calculate`, `pwc_gen_report`. Check that the report shows the real LUT and EBR counts; an empty design
  gives meaningless numbers. When sweeping the activity factor use `pwc_set_af <af> -keepClocksAF`.
- **Deliverables:** `doc/XO4_OLED_FPGA_Usage_and_Power.md` and one Word project report with block diagrams
  (architecture, IP internals, address map, SPI timing, start-up sequence, orientation, flow, usage and power charts).

## 8. Working rules

- **Do not wait on blocking tools.** Use the detached variants (`propel_execute_detached`, `radiant_build_detached`) and poll
  the log or the output files. After any call that hangs or is interrupted, check the result on disk before retrying.
- **Verify before claiming.** A finished build, a successful programmer run or a compiled firmware does not show that the
  board works. Say what was observed on the board and what was not.
- **Never edit generated files** under a project `lib/` folder. Change parameters with scripted Propel sessions and
  regenerate. Take a backup of the SoC folder before every regenerate.
- **Do not change installed IP, the catalogue or toolchain files** without asking. Installing the new `.ipk` is the one
  agreed exception.
- **Keep the driver call names.** New behaviour goes into new functions or new arguments.
- **Ask before** programming flash, deleting files or overwriting a project file that was not created in this session.
- **Reply briefly,** state results with numbers, and do not repeat questions that the documents answer.

## 9. Known pitfalls

- The old FIFO source in the generated IP library contained a second driver for the read index, which stops synthesis
  (multiple drivers). Write the FIFO with one driver per register.
- Display supplies tied high leave the Pmod OLED unpowered. VBATC and VDDC are active low.
- D/C# belongs on PMOD pin 7 (G11), not on C11.
- Radiant reports a TCK placement error if the JTAG ports have no I/O type; locking them to their pins is rejected,
  because the tool owns those pins.
- The CPU did not start until the reset was gated by the PLL lock, as in the sibling design on the same board.
- The Radiant project file (`.rdf`) keeps the old IP version after a Propel replace: point it to the new `.ipx`.
- Memory initialisation is embedded in the generated `system0.v`; a new `.mem` has no effect until `system0` is
  regenerated. A bitstream older than the last source change contains the old firmware: compare file times.
- Orientation naming: the first naming made the upside-down mode send the same commands as the old init, so nothing
  changed on the display. Define the modes by the commands (A1/C8 and A0/C0) and check the result on the board.
- A power calculation without the routed database loaded reports an empty design.

## 10. Acceptance criteria

- Simulation of `oled_4wire`: zero errors.
- Radiant: no errors, 0 failing endpoints in setup and hold, constraint coverage above 99 percent.
- The `.ipk` installs, and its documentation lists all driver functions.
- The board shows the logo and the scrolling text in the selected orientation, the LEDs run and the console prints the
  start-up lines.
- The design is programmed in SRAM and in flash, and both programmer logs end with `Operation: successful.`
- The two deliverables of section 7 exist and state their assumptions and limits.

## 11. References

- ARM AMBA 3 APB Protocol Specification (ARM IHI 0024) and AHB-Lite Protocol Specification (ARM IHI 0033).
- IEEE Std 1076-1993 (VHDL), IEEE Std 1149.1 (JTAG), JEDEC JESD3 (programmer data format).
- Digilent Pmod OLED reference manual and schematic (document 500-222), SSD1306 datasheet.
- Lattice Radiant 2026.1.1 and Propel 2026.1.1 documentation, MachXO4 Development Board User Guide (FPGA-EB-02073-1-0).
- No internal company policy is referenced; no policy number applies.
