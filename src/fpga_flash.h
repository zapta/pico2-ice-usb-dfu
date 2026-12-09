// SPDX-License-Identifier: MIT OR Apache-2.0
//
// The FPGA's configuration flash (a W25Q32 SPI NOR flash), reached
// through the RP2350's SPI controller.
//
// Call fpga_flash_open() first: it holds the FPGA in reset, so the
// RP2350 owns the bus, and wakes the flash up. fpga_flash_close()
// gives the bus back; it doesn't restart the FPGA.

#ifndef FPGA_FLASH_H
#define FPGA_FLASH_H

#include <stdbool.h>
#include <stddef.h>
#include <stdint.h>

#define FPGA_FLASH_PAGE_SIZE    256u    // the most one program command writes
#define FPGA_FLASH_SECTOR_SIZE  4096u   // the smallest area one erase clears

void fpga_flash_open(void);
void fpga_flash_close(void);

void fpga_flash_read(uint32_t addr, uint8_t *buf, size_t len);

// Each returns false when the flash stays busy past its time limit.
bool fpga_flash_erase_sector(uint32_t addr);
bool fpga_flash_program_page(uint32_t addr, const uint8_t *data, size_t len);

size_t fpga_flash_diag(uint8_t *out);

uint8_t fpga_flash_sr1(void);

#endif
