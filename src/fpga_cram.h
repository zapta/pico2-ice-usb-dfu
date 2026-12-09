// SPDX-License-Identifier: MIT OR Apache-2.0
//
// Loading a bitstream straight into the FPGA's configuration memory
// (CRAM), without touching its flash. The design runs until the FPGA
// is reset or powered off; then it boots from the flash again.
//
//   fpga_cram_open();           // resets the FPGA into SPI slave mode
//   fpga_cram_write(...);       // the bitstream, in any number of pieces
//   ok = fpga_cram_close();     // true when the FPGA started the design

#ifndef FPGA_CRAM_H
#define FPGA_CRAM_H

#include <stdbool.h>
#include <stddef.h>
#include <stdint.h>

// Loads the PIO program. Call once at startup.
void fpga_cram_init(void);

void fpga_cram_open(void);
void fpga_cram_write(const uint8_t *data, size_t len);

// Ends the load and gives the bus back. Returns true when the FPGA
// reports it is configured (CDONE high). On failure the FPGA is left
// in reset.
bool fpga_cram_close(void);

#endif
