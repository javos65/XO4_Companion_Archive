# XO4 Companion Chip (VICII and SID)

> **Important:** Git has moved to a new location: https://github.com/javos65/VICSID_Companion_Chip

## Overview

- A retro "companion chip" for the MachXO4 Companion board (LFMXO4-110HC), controlled by an Arduino (or any Small MCU) over SPI (12 MHz, DMA).
- Video: VIC 2.0.0 with registers, colour lookup table, sprites, scrolling and HDMI/DVI output (720 x 480p, 59.94 Hz, 27 MHz pixel clock, 135 MHz TMDS).
- Sound: sid6581 with 3 voices and a filter, played through PWM audio on a PMOD-connected amplified speaker; the sidplayer IP provides 8 play slots.

## Block diagram

![Block diagram of the VICII design 0x2B](images/MKR_VIC_Diagram1.png)

## Start-up screen

![Start-up screen: XO4 COMPANION V2B, VICII 6569, SID 6581](images/Startup.jpg)

## Documents in this folder

- `VICII_Project_Summary.pdf`: project summary.
- `Arduino_XO4VicII_Library.pdf`: Arduino library description.
- `VIC_SID_Companion_Story.pdf`: project story.

> **Important:** Git has moved to a new location: https://github.com/javos65/VICSID_Companion_Chip
