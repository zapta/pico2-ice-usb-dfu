// SPDX-License-Identifier: MIT OR Apache-2.0
//
// pico-sdk board header for the pico2-ice (RP2350B and iCE40UP5K).
//
// Only what pico-sdk itself needs: chip variant, boot flash and crystal.
// The firmware's own pin assignments are in src/board.h.
//
// NOTE: pico-sdk also includes this header from assembler, so it must
// contain only preprocessor directives.

#ifndef BOARDS_PICO2_ICE_H
#define BOARDS_PICO2_ICE_H

pico_board_cmake_set(PICO_PLATFORM, rp2350)

#define PICO2_ICE

// --- RP2350 variant: the B package, with 48 GPIOs ---
#define PICO_RP2350A 0

// Some crystals on this board take longer than usual to start.
#ifndef PICO_XOSC_STARTUP_DELAY_MULTIPLIER
#define PICO_XOSC_STARTUP_DELAY_MULTIPLIER 64
#endif

// --- The RP2350's own boot flash (holds this firmware) ---
#define PICO_BOOT_STAGE2_CHOOSE_W25Q080 1

#ifndef PICO_FLASH_SPI_CLKDIV
#define PICO_FLASH_SPI_CLKDIV 2
#endif

pico_board_cmake_set_default(PICO_FLASH_SIZE_BYTES, (4 * 1024 * 1024))
#ifndef PICO_FLASH_SIZE_BYTES
#define PICO_FLASH_SIZE_BYTES (4 * 1024 * 1024)
#endif

pico_board_cmake_set_default(PICO_RP2350_A2_SUPPORTED, 1)
#ifndef PICO_RP2350_A2_SUPPORTED
#define PICO_RP2350_A2_SUPPORTED 1
#endif

#endif
