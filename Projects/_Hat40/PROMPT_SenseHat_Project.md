# Prompt: Build the MachXO4 Sense HAT SoC

## Role

You are a Lattice FPGA design engineer working with Lattice Propel and Radiant 2026.1 through the available MCP tools.

## Goal

Build a RISC-V SoC on the MachXO4 Companion board (LFMXO4-110HC-6BBG256I) that drives and reads a Raspberry Pi Sense HAT (V2) over I2C and reports on a UART. Deliver a bitstream that is programmed and verified on the board, the firmware, a custom BSP IP package and its documentation.

## Rules

- Read `lattice://operational_advisory` and `lattice://workflow` first, then load each workflow phase resource when you enter that phase.
- `validate_topology` and `validate_timing` are hard gates. Do not report completion unless both pass.
- Open a design plan with `design_plan_open` and record every decision and deviation.
- Take IP parameters, pin locations and register maps from the datasheets in `doc/`, the board schematic or the IP catalogue. Do not invent them.
- Ask the user before any hard-to-reverse or outward-facing action, such as programming the device.
- The design has no external flash or SPI memory interface. Do not add one.

## Hardware

- **Board:** MachXO4 Companion board with the Sense HAT on the 40-pin header.
- **Serial:** on-board FTDI USB-UART, 19200 baud, 8N1.
- **Programming:** `pgrcmd.exe -infile <xcf>`. Use `constraints\program_sram.xcf` for a volatile load or `constraints\program_flash.xcf` for the device's internal configuration memory. The MCP `radiant_program` returns an empty transcript on this host.

## SoC Requirements

- **CPU:** `riscv_sm` at 24 MHz with no M extension. Compile with `-march=rv32i -mabi=ilp32`. The image must contain no hardware multiply or divide instructions.
- **Clocks:** 24 MHz CPU, 12 MHz peripherals.
- **Memory:** `sysmem0`, 16 KB, initialised with the firmware (two-pass build).
- **UART:** connected to the FTDI, 19200 8N1.
- **GPIO:** 7 lines.
  - Lines 0 to 3: board LEDs, outputs.
  - Line 5: Sense HAT reset, output.
  - Line 6: INT1, the HAT joystick interrupt, input on ball K14, LVCMOS33, no pull, active high.
- **Interrupt:** connect `gpio0_inst/INTR` to `cpu0_inst/IRQ_S0` (PIC source 0), edge type, rising polarity, write-1-to-clear. The interrupt routine only clears the status and counts; the main loop does the I2C work.
- **I2C:** the EFB secondary I2C (I2C2) at 100 kHz, through the `lscc_efb` IP.
- **Custom IP `SenseHat_efb` 1.0.0:** a wrapper around the EFB I2C that carries the BSP drivers. It depends on `lscc_efb`, and the documentation must say so.
- **Constraints:** `constraints\sensehat_soc.pdc` for pins and `constraints\sensehat_soc.sdc` for clocks and false paths on the asynchronous GPIO.

## Devices on the I2C Bus

```
                 riscv_sm CPU -- system bus -- sysmem0, GPIO, UART, PIC
                                     |
                         SenseHat_efb (BSP) on lscc_efb
                                     | I2C2, 100 kHz
   +----------+---------+---------+-------------+------------+-----------+
   | ATTINY88 | LPS25H  | HTS221  | LSM9DS1 A/G | LSM9DS1 Mag| TCS3400   |
   | 0x46     | 0x5C    | 0x5F    | 0x6A        | 0x1C       | 0x39      |
   | LED 8x8  | press.  | humid.  | accel, gyro | magnetic   | colour    |
   | joystick | temp.   | temp.   | temp.       | field      | C, R, G, B|
   +----------+---------+---------+-------------+------------+-----------+
   Supported by the BSP but not used: TCS34725 / TCS3472x colour sensor (tcs34725).
```

| Device | Address | ID register | Expected ID | Driver |
|---|---|---|---|---|
| ATTINY88 (LED matrix, joystick) | 0x46 | none | none | `SenseHat_efb` |
| LPS25H pressure, temperature | 0x5C | 0x0F | 0xBD | `lps25h` |
| HTS221 humidity, temperature | 0x5F | 0x0F | 0xBC | `hts221` |
| LSM9DS1 accelerometer, gyroscope | 0x6A | 0x0F | 0x68 | `lsm9ds1` |
| LSM9DS1 magnetometer | 0x1C | 0x0F | 0x3D | `lsm9ds1` |
| TCS3400 colour | 0x39 | 0x92 | 0x90 (mask 0xFC) | `tcs3400` |

Device facts the drivers must respect:

- **ATTINY88:** the LED framebuffer is 193 bytes (an offset byte plus 64 pixels of 3 bytes). The joystick register is 0xF2: DOWN 0x01, RIGHT 0x02, UP 0x04, CENTER 0x08, LEFT 0x10.
- **LPS25H, HTS221:** set sub-address bit 7 (0x80) for auto-increment. The HTS221 needs its calibration read from 0x30 to 0x3F.
- **LSM9DS1:** read the magnetometer one register per transfer.
- **TCS3400:** absolute register addresses, no command byte. Write the reserved CONFIG bit (register 0x8D = 0x40), wait 3 ms between PON and AEN, and read channel data as 2-byte pairs on even addresses.

## Firmware Requirements

- **Size:** compile with `-Os -msave-restore -flto -ffunction-sections -fdata-sections` and link with `--gc-sections`. Target about 10 KB of code. Linker heap 0x40, stack 0x800. Propel regenerates makefiles with `-O2`, so reapply the flags afterwards.
- **BSP drivers** in `src/bsp/driver/SenseHat_efb/`: `SenseHat_efb`, `lps25h`, `hts221`, `lsm9ds1`, `tcs3400` and the alternative `tcs34725`. Use integer arithmetic only and give each driver documented error codes.
- **Start-up UART output**, in this order:
  1. `SENSE HAT KNIGHT RIDER 1.0 (RISC-V SM 24 MHz, EFB I2C2 100 kHz, 19200 8N1)`
  2. `I2C init: ok, SCL 100 kHz`
  3. `HAT reset done`
  4. `I2C scan 0x08..0x77:` followed by a table with the columns Device, Address, ID and Status (OK or NOT OK), one row for each device in the table above.
- **LED matrix:** a Knight Rider sweep with a fading trail that bounces automatically.
  - Joystick UP and DOWN move the trail between rows.
  - LEFT and RIGHT step the colour through 8 hues (red, orange, yellow, green, cyan, blue, violet, magenta) and print the hue name.
  - CENTER pauses the sweep.
- **Joystick:** read register 0xF2 when the INT1 counter changes, plus a 1 s safety poll.
- **Sensor report:** on each joystick press print pressure, humidity, all temperatures, acceleration (mg), angular rate (mdps), magnetic field (mgauss) and the colour values (clear, red, green, blue, normalised RGB, saturation flag), one line per sensor.
- **Heartbeat:** one board LED at 500 ms. All other board LEDs stay off.

## Procedure

1. Open the design plan and record the architecture.
2. Create the Propel session and the `sensehat_soc` design with the components above.
3. Install the `SenseHat_efb` IP from the local IP library.
4. Generate the SoC and run `propel_check_generated_sources`.
5. Generate, build and compile the firmware with a clean build.
6. Add the firmware to `sensehat_soc` with `add_firmware_to_proj` and confirm with `check_memory_init_applied`.
7. Run the Radiant build with `radiant_build_detached` and `radiant_build_wait`.
8. Pass `validate_topology` and `validate_timing`, with zero failing endpoints.
9. Program the device with `pgrcmd` and check the UART output.

## Deliverables

- The programmed device and the bitstream.
- The firmware project `sensehat_fw`.
- `custom_SenseHat_efb_1.0.0.ipk`, a flat zip containing `address_space.xml`, `bus_interface.xml`, `memory_map.xml`, `metadata.xml`, `doc/EULA.txt`, `doc/introduction.html`, `driver/*` and `rtl/SenseHat_efb.v`. The `introduction.html` explains the Sense HAT, the address window, every device, every driver function with an example, and the dependency on `lscc_efb`.
- The updated design plan.

## Acceptance Criteria

- The UART shows the start-up lines and a table with all six devices OK.
- The heartbeat LED blinks and the other board LEDs are off.
- Joystick UP, DOWN, LEFT and RIGHT change the trail row and hue, and every press prints the sensor report.
- The timing gate passes, the code is about 10 KB or smaller, and the image has no hardware multiply or divide.

## Known Pitfalls

- An `rv32im` build fails at run time. Use `rv32i`.
- The TCS3400 (ID 0x90) is not a TCS34725. Use the TCS3400 register map.
- To change the INT1 connection use `sbp_modify_port`, since `sbp_delete` and `sbp_add_port` fail. The interface name is `INTR`.
- String replacement in generated makefiles can fail silently on CRLF line endings. Use targeted edits.
- A firmware compile can report a stale ELF. Use a clean build.
