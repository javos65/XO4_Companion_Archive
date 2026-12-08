# Prompt: regenerate the RISC-V BASIC V2 (integer) project on the MachXO4 Companion board

Use this prompt in Claude Code with the `lattice-prompt` MCP server connected (Propel 2026.1.1, Radiant 2026.1.1).
Work in the project folder `C:\lscc\workspace\MachXO4C_DVI_BASIC`. Keep all documents in its `doc` folder.
Ask for the user's explicit approval before every programming of the board (SRAM or flash); one approval covers one run.

---

## 1. Goal

Turn the **MachXO4 Companion board Rev A (LFMXO4-110HC-6BBG256I)** into a small home computer: a RISC-V SoC runs an
**integer BASIC V2 interpreter** (the Commodore 64 dialect, 32-bit signed integers, no floating point).

- Input: the serial terminal (FTDI USB serial, 115200 baud, 8N1).
- Output: a DVI monitor through the custom Propel IP **DVI_Mon1 1.1.0** (`JVos:ip:dvi_mon1:1.1.0`) on CSI connector J7 and
  an Adafruit RP2350 22-pin FPC HSTX-to-DVI adapter.
- Storage: the top 1 MB of the 8 MB SPI flash U7 (IS25LP064A) acts as C64 disk drive 8.
- Start banner: `**** RISC-V BASIC V2 (INTEGER) ****`, then `40K RAM SYSTEM  nnnnn BASIC BYTES FREE`, one blank line, `READY.`
  Do not use Commodore names or ROM contents.

Start from a copy of the project `MachXO4C_CSI_DVI_Mono1` (SoC with RISC-V nano, UART, GPIO and DVI_Mon1). Its own
prompt is `MachXO4C_CSI_DVI_Mono1\doc\DVI_Mono1_Prompt.md`; the DVI_Mon1 IP is described there.

## 2. SoC (Propel, `soc/Soc_HW/Soc_HW/Soc_HW.sbx`)

| Instance | IP | Settings | Address |
|---|---|---|---|
| cpu0_inst | riscv_nano 1.2.0 | C_EXT = true (rv32ic), 48 MHz | - |
| system0_inst | system_memory 2.6.0 | AHBL, ADDR_DEPTH 8192 x 32 (32 KB, the maximum on this device), EBR, PORT_COUNT 2, INIT_MEM true, INIT_FILE `../../../XO4_SW/Debug/XO4_SW.mem`, REGMODE true, sync reset, byte enables | 0x0000_0000 |
| basicram0_inst | custom ahbl_ram 1.0.0 (section 3) | 8 KB, no init | 0x0000_8000 on ahbl0 AHBL_M02 |
| ahbl0_inst | ahb_lite_interconnect 1.6.0 | 3 slaves: basicram0, APB bridge | - |
| ahbl2apb0_inst / apb0_inst | ahb_lite_to_apb_bridge 1.2.0 / apb_interconnect 1.5.0 | 4 APB slaves | - |
| uart0_inst | uart 1.6.0 | 115200 baud, SYS_CLOCK_FREQ 48.0, **FIFO true**, interrupt to cpu0 irq1 | 0x1000_0000 |
| gpio0_inst | gpio 1.8.1 | 4 LEDs | 0x1000_0400 |
| dvi0_inst | DVI_Mon1 1.1.0 | SCREEN_SIZE 70x50, FONT_TYPE C64 style, TEXT_COLOR Light Blue, BG_COLOR Blue, BORDER_COLOR Light Blue | 0x1000_0800 |
| efb0_inst | lscc_efb 1.3.0 | SPI master on the user SPI port (MASTER_SPI_PORT=EFB_USER in the PDC), 8 MHz SCK | - |
| IS25LP064A_efb0_inst | custom IS25LP064A_efb 1.0.0 | APB driver for the flash through efb0 | 0x1000_0C00 |
| pll0_inst | pll 3.0.1 | 12 MHz (pin T9) to 48 MHz (CPU and bus) | - |
| pll_dvi_inst | pll 3.0.1 | 12 MHz to 25.2 MHz pixel and 126 MHz serial clock (640 x 480 at 60 Hz) | - |

- Both PLLs take the 12 MHz board clock directly. The CPU and video clocks are asynchronous.
- Flash pins (from the schematic): SCK P6, MOSI P13, MISO T6, CS R5; WP# N7 and HOLD# M7 tied high.
- The constraint file is `soc/Soc_HW/dvi_mon.pdc`; take every pin from the board schematic, never guess it.
- Radiant project: `soc/Soc_HW/dvi_mon.rdf`. Its Source entries must point to
  `Soc_HW/lib/custom/module/basicram0/1.0.0/basicram0.ipx` and `Soc_HW/lib/JVos/ip/dvi0/1.1.0/dvi0.ipx`.

## 3. Custom IP ahbl_ram 1.0.0 (`custom:module:ahbl_ram:1.0.0`)

Install it in `C:\Users\jvos\PropelIPLocal\custom_module_ahbl_ram_1.0.0` (metadata.xml for LFMXO4, bus_interface.xml with
one AMBA3 AHB-Lite slave AHBL_S0, memory_map.xml range 8192, rtl/ahbl_ram.v, doc, plugin).

- Ports: `clk_i`, `rst_n_i`, `ahbl_hsel_i` ... `ahbl_hrdata_o`.
- Four byte lanes of 2048 x 8 (8 EBR). Decode **only HADDR[12:2]**; the interconnect selects the block with HSEL.
- Address phase: a read starts the EBR read; a write stores word address and byte lanes (from HSIZE and HADDR[1:0]).
- Data phase: the write data goes into the EBR. A read that directly follows a write to the same word gets the new bytes by
  forwarding, because the EBR still returns the old data in that cycle.
- HREADYOUT always 1, HRESP always OKAY.

Why: a second `system_memory` at 0x8000 hangs the CPU, because its RTL compares the absolute HADDR with its own END_ADDR
(8191) and answers every access above it with an AHB error. EDIT_ADDRESS cannot fix this.

## 4. Memory map and linker script (`XO4_SW/src/linker.ld`)

- MEMORY: `system0_inst` org 0x0 len 0x8000; `basicmem0_inst` org 0x8000 len 0x2000 (data only).
- Sections in system0: .text, .rodata, .data, .bss, no heap (`_HEAP_SIZE` 0), stack 0xA00 right after .bss, then
  `.basic_ram` (NOLOAD) with `_basic_ram_start`.
- `_basic_ram_end = ORIGIN(basicmem0_inst) + LENGTH(basicmem0_inst)` (absolute 0xA000), `_ram_top = _basic_ram_end`, and an
  ASSERT that basicmem0 follows system0. The BASIC area runs without a gap from the stack top through 0x8000 to 0xA000.
- Read these symbols in C with a `norelax` `la` (`SYM_ADDR` macro in basic_port_xo4.c): with relaxation a gp-relative
  form chosen in an early pass can end up out of range.

## 5. Firmware build (`scripts/build_fw.ps1`)

- Compiler `riscv-none-embed-gcc` from the Propel SDK. Flags: `-march=rv32ic -mabi=ilp32 -msmall-data-limit=8
  -msave-restore -Os -fsigned-char -ffunction-sections -fdata-sections -Wall --specs=picolibc.specs
  -DPICOLIBC_INTEGER_PRINTF_SCANF -DLSCC_STDIO_UART_APB -DINST_C_EXT`; link with `-nostartfiles -Wl,--gc-sections`.
- Sources: main.c, terminal.c, utils.c, every .c of `src/basic`, every .c/.S of `src/bsp/driver`.
- The script deletes *.o and the ELF first, so a failed compile cannot link stale objects, then writes XO4_SW.bin.
- `XO4_SW/src/bsp/sys_platform.h`: UART0_INST_SYS_CLK must be 48.0 (uart_init computes the divisor from it).
- After a BSP regeneration copy the DVI_Mon1 1.1.0 driver (`dvi_mon1.c/.h`, with `dvi_mon1_set_border` and
  `dvi_mon1_get_border`, register BORDER 0x28) into `XO4_SW/src/bsp/driver/dvi_mon1`.
- Keep the BASIC package outside `src/bsp` (in `src/basic`): Propel regeneration overwrites `src/bsp`.
- The code is about 21.9 KB.

## 6. BASIC interpreter package (`XO4_SW/src/basic`)

Plain C, no `printf`, no `malloc`. Only `basic_port_xo4.c` uses the board; the interface is `basic_port.h`.

| File | Content |
|---|---|
| basic.h / basic.c | `basic_init`, `basic_run_forever`; banner, READY loop, line editor (80 characters, backspace, upper case outside quotes, CR, LF or CR+LF) |
| basic_int.h | tokens, error codes, line layout (2-byte number, 1-byte length, tokens, 0), value and variable types |
| tokenize.c | keyword table in C64 token order 0x80-0xCB, extensions CLS 0xCC, COLOR 0xCD, DIR 0xCE, SCRATCH 0xCF; first-character index; LIST |
| program.c | store, replace and delete lines (0 to 63999) |
| exec.c | statements, FOR/GOSUB stack of 32, PRINT (10-column zones, TAB, SPC), DATA/READ/RESTORE, INPUT, GET, DEF FN, POKE, logical files, errors and BREAK |
| expr.c | precedence `^`, unary `-`, `* /`, `+ -`, relations, NOT, AND, OR (bitwise, true = -1); `/` truncates toward zero; overflow gives ?OVERFLOW |
| vars.c | variables with two significant characters (A, A%, A$ all 32-bit or string), arrays (default 0..10, up to 8 dimensions), TI (read-only, 60 Hz), TI$ (settable "HHMMSS") |
| strings.c | string area growing down, temporary strings per statement, garbage collection |
| disk.c | drive 8 (section 7) |
| basic_port.h / basic_port_xo4.c | port layer (below) |

Functions: ABS, SGN, INT, SQR (integer), RND (n > 0 gives 1..n; 0 reseeds from the clock; < 0 reseeds with n), FRE, POS,
PEEK, LEN, ASC, VAL, STR$, CHR$, LEFT$, RIGHT$, MID$, FN. SIN, COS, TAN, ATN, LOG, EXP and USR give ?ILLEGAL QUANTITY;
WAIT, SYS and CMD give ?SYNTAX. POKE is allowed only inside the BASIC area. ESC or Ctrl-C stops a program (BREAK IN nnn,
CONT continues). Error texts follow the C64 list (NEXT WITHOUT FOR ... LOAD).

Extensions:

- `CLS`: clear screen, cursor home.
- `COLOR text [,background [,border]]`: C64 colour numbers 0..15; an omitted colour is kept; outside 0..15 gives
  ?ILLEGAL QUANTITY. The text and background colour apply to the whole screen (the IP has one colour register).
- `DIR ["pattern"]`: directory on the screen without replacing the program. `LOAD"$",8` keeps the C64 behaviour and replaces it.
- `SCRATCH "pattern"`: same as `OPEN 15,8,15,"S:pattern"`.

Port layer (basic_port_xo4.c):

- UART receive by interrupt: `pic_init`, ISR on S_INT_PIC0 + UART0_INST_IRQ, `ier = RX`, a 256-byte ring buffer, XON/XOFF
  flow control (XOFF at 128, XON at 32). ESC and Ctrl-C set a break flag in the ISR. Leave the BSP files unchanged.
- Screen: DVI_Mon1 driver, light blue on blue at start-up, C64 codes 147 (clear) and 19 (home).
- Palette `c64_rgb565[16]`: 0 black 0x0000, 1 white 0xFFFF, 2 red 0xF800, 3 cyan 0x07FF, 4 purple 0xB01F, 5 green 0x0600,
  6 blue = DVI_MON1_C64_BLUE, 7 yellow 0xFFE0, 8 orange 0xFC00, 9 brown 0x8A22, 10 light red 0xFB0C, 11 dark grey 0x4208,
  12 grey 0x8410, 13 light green 0x87F0, 14 light blue = DVI_MON1_C64_LIGHT_BLUE, 15 light grey 0xC618 (vivid versions; the
  user found the original C64 tones too muted).
- `port_color(fg, bg, border)`: a negative bg or border keeps the current one; the border uses `dvi_mon1_set_border`.
- Time: count the rising edges of the DVI VBLANK status bit (60 Hz) in `port_poll`, which is called per statement and per character.
- Disk: `is25lp064a_efb_init`, `is25lp064a_set_sck` to 8 MHz, probe; area 0x700000-0x7FFFFF; on a protection error clear the
  block protection once and retry the erase.

## 7. Disk drive 8 (disk.c)

- The first 16 KB slot holds the disk header ('DSK1', ID, name); 63 slots of 16 KB follow, each with a 32-byte header
  ('BAS1', length, checksum, reserved, 16-character name) and the tokenized program.
- SAVE writes a free slot, writes the header last, reads back, and only then erases an older copy. An existing name without
  `@0:` gives status 63.
- `LOAD "NAME",8[,1]`, `LOAD "*",8`, `?` and `*` wildcards, `VERIFY`, `LOAD "$",8` (directory as a program, `$0:A*` filters).
- Command channel 15: S, R, C, N, I, V, UJ; `INPUT#15,EN,EM$,ET,ES` reads the status; power-up status 73 "RISC-V DOS V1.0".
- Device 8 is the default. Only LOAD and VERIFY give BASIC errors; drive problems go to the status channel.
- Data files (secondary address other than 15) are not supported.

## 8. Build order

1. Build the firmware: `scripts/build_fw.ps1`; check that the ELF was rebuilt.
2. `bin2mem` to `XO4_SW/Debug/XO4_SW.mem`.
3. `propel_session_open` on `soc/Soc_HW/Soc_HW/Soc_HW.sbx`; `propel_config_ip` system0_inst with the install path of
   system_memory, `preserve_inherited_params=false` and **all** settings of section 2; `propel_execute_detached` and
   `propel_execute_wait`; then `check_memory_init_applied` (system0 must report firmware_applied true).
4. `radiant_build_detached` on `soc/Soc_HW/dvi_mon.rdf`, `radiant_build_wait`.
5. `validate_timing` on `soc/Soc_HW` (0 failing endpoints at all corners) and `validate_topology`. Both are hard gates.
6. Ask for approval, then program (section 9).

Expected result of the last build: 4307 LUT4 (46%), 2060 registers, 45 of 48 EBR, 2 of 2 PLL, 1 of 1 EFB; CPU clock
60 MHz achieved for 48 MHz required, DVI serial 150 MHz for 126 MHz.

## 9. Programming

- Chain files in `soc/Soc_HW/program`: `program_sram.xcf` (.bit, Fast Configuration) and `program_flash.xcf` (.jed,
  Non Volatile Configuration Memory (FLASH), Erase,Program,Verify).
- **Full tristate**: `<IOState>HighZ</IOState>`, `<PreloadLength>760</PreloadLength>` and `<IOVectorData>0x` followed by
  exactly **190** F digits. Compare every chain file with the user's GUI-saved `soc/Soc_HW/source/impl_1.xcf` and count the
  digits before each run. (A file copied from another project had 189 digits; the flash start then failed.)
- Flash: `JedecChecksum` must equal the C field of the new `impl_1/dvi_mon_impl_1.jed` (regex `^C([0-9A-F]{4})\*`) after
  every rebuild.
- Run `programmerc.exe` with a Tcl script: `pgr_project open {<xcf>}`, `pgr_program set -cable USB2 -portaddress FTUSB-0`,
  `pgr_program run`, `pgr_project close`. The verdict is the new part of `%APPDATA%\LatticeSemi\DiamondNG\programmer.log`
  ("Operation: successful"); the radiant_program tool always reports "failed", and programmerc prints nothing.

## 10. Test on the board

- Start screen and `READY.`; `PRINT 2^30`, string functions, `FOR` loops, `GOSUB`.
- Paste a long program into the terminal: nothing may be lost.
- `DIM A(2500)` and a loop over all elements (crosses 0x8000): must print OK.
- `COLOR 1,0,2` (white on black, red border), `COLOR 16` (?ILLEGAL QUANTITY), `CLS`.
- `SAVE "TEST"`, `NEW`, `DIR`, `LOAD "TEST"`, `VERIFY "TEST"`, `SCRATCH "TEST"`, `OPEN 15,8,15,"I":INPUT#15,A,B$,C,D`.
- `programs/primes666.bas`: the first 66 primes from 666 (673 to 1117) in a table of 6 columns.
- Power cycle after flash programming: the board must start BASIC from flash.

## 11. Lessons learned

- Propel session queues replay old commands: after a failed or changed configuration open a new session.
- `propel_config_ip` on an inherited instance resets every setting you do not restate.
- An address segment for basicram0 must name `ahbl0_inst/AHBL_M02` as the manager (`cpu0_inst/AHBL_M1_DATA` gives ERROR 2355070).
- Upgrade dvi0 with `sbp_upgrade_component -component dvi0_inst -version 1.1.0` through `propel_queue_command`, then fix the
  .ipx path in dvi_mon.rdf.
- A stale `soc/Soc_HW/Soc_HW/sbx.lock` (its PID no longer running) makes the next propelbldc run wait forever with an empty
  log. Ask the user to end the waiting propelbldc and for permission to delete the lock; do not stop processes yourself.
- After `job_cancel` on a Radiant build the Synplify child processes keep running and break the next build: wait for them.
- `sys_platform.h` once had CPU0_INST_C_EXT False, so every BSP file failed to compile and old objects were linked;
  build_fw.ps1 passes `-DINST_C_EXT` and deletes *.o first.
- Pasting lost characters until uart0 FIFO was enabled and the CPU clock went to 48 MHz; the receive interrupt alone was not enough.
- There is no host C compiler on this PC: all interpreter tests run on the board.
- The UTF-8 byte order mark breaks a `.mem` file; always write it with `bin2mem`.
- Never program the board without the user's explicit approval for that run.

## 12. Deliverables (all in `doc`)

- This prompt: `doc/MachXO4C_DVI_BASIC_Prompt.md`, and as a Word document `doc/MachXO4C_DVI_BASIC_Prompt.docx`
  (`python scripts/prompt_to_docx.py`).
- Project report as a Word document: `doc/MachXO4C_DVI_BASIC_Project_Report.docx`, and as a web page
  `doc/MachXO4C_DVI_BASIC_Project_Report.html`: hardware blocks, block diagram, memory map, resources and timing,
  firmware functions, the BASIC language with the extra commands, disk drive, build and programming, example program,
  status, project documents. Rebuild: `python scripts/report_figures.py` (renders `doc/figures/*.png` from the SVGs of the
  HTML report with headless Edge), then `python scripts/make_report_docx.py`.
- Propel and Radiant projects, firmware sources, `.mem`, `.bit` and `.jed`, the chain files and `programs/primes666.bas`.
