// SPDX-License-Identifier: MIT OR Apache-2.0
//
// RP2350 pins of the pico2-ice used by this firmware, and the FPGA
// pins they reach. Everything board-specific the firmware uses is here.

#ifndef BOARD_H
#define BOARD_H

// --- FPGA control ---
#define BOARD_FPGA_CRESET_PIN   31  // ICE_RST: low holds the FPGA in reset
#define BOARD_FPGA_CDONE_PIN    40  // ICE_DONE: high once the FPGA is configured
                                    // (open drain: the FPGA only pulls it low)
#define BOARD_FPGA_CLOCK_PIN    21  // ICE_CLK, FPGA pin 35, driven by clock GPOUT0
#define BOARD_FPGA_CLOCK_HZ     12000000u  // the board's 12 MHz crystal

// --- SPI bus shared by the RP2350, the FPGA and the FPGA's flash ---
// One chip select serves both the flash and the FPGA's configuration
// port. The FPGA samples it when it leaves reset: high (the pull-up)
// makes it boot from the flash, low makes it wait for a bitstream
// over SPI (CRAM loading).
#define BOARD_SPI               spi0
#define BOARD_SPI_SCK_PIN       6   // ICE_SCK
#define BOARD_SPI_CS_PIN        5   // ICE_SSN
#define BOARD_SPI_TO_FLASH_PIN  7   // ICE_SO: RP2350 -> flash (spi0 TX)
#define BOARD_SPI_TO_RP_PIN     4   // ICE_SI: flash -> RP2350 (spi0 RX),
                                    // and RP2350 -> FPGA when loading CRAM

// --- The FPGA's configuration flash (W25Q32, 4 MB) ---
#define BOARD_FLASH_SIZE        (4u * 1024u * 1024u)

// --- UARTs between the RP2350 and the FPGA ---
// UART A: RP2350 uart0. FPGA pin 9 receives, FPGA pin 11 transmits.
#define BOARD_UART_A            uart0
#define BOARD_UART_A_TX_PIN     28  // -> FPGA pin 9
#define BOARD_UART_A_RX_PIN     29  // <- FPGA pin 11
// UART B: RP2350 uart1, on the RP-ICE PMOD. FPGA pin 26 receives,
// FPGA pin 23 transmits.
#define BOARD_UART_B            uart1
#define BOARD_UART_B_TX_PIN     24  // -> FPGA pin 26
#define BOARD_UART_B_RX_PIN     25  // <- FPGA pin 23

// The board has two RGB LEDs. D2 is the RP2350's alone: its cathodes go
// through 1 kOhm resistors (R17, R18, R19) to GPIO 1 (LED_R), GPIO 0
// (LED_G) and GPIO 9 (LED_B), and nothing else is on those nets (the
// schematic, Board/Rev2/pico2-ice.kicad_sch in tinyvision-ai-inc/pico2-ice;
// pico-ice-sdk's boards/pico2_ice.h agrees). Active low. status_led.c
// shows the firmware's state on it. D4 (ICE_LED_*) is the FPGA's, on its
// RGB LED driver pads: FPGA designs drive it.
#define BOARD_LED_RED_PIN       1
#define BOARD_LED_GREEN_PIN     0
#define BOARD_LED_BLUE_PIN      9

#endif
