// SPDX-License-Identifier: MIT OR Apache-2.0
//
// The iCE40 FPGA: its clock, its reset and its configuration status.

#ifndef FPGA_H
#define FPGA_H

#include <stdbool.h>

// Starts the FPGA's clock and boots the FPGA from its flash.
void fpga_init(void);

// Holds the FPGA in reset, so it drives none of the shared SPI pins.
void fpga_hold_reset(void);

// Lets go of the shared SPI pins, releases the FPGA's reset and waits
// for it to load its configuration from the flash. Returns true when
// the FPGA reports it is configured (CDONE high). On failure the FPGA
// is held in reset again.
bool fpga_boot_from_flash(void);

// True when the FPGA reports it is configured (CDONE high).
bool fpga_is_configured(void);

// Puts every shared SPI pin back to an input, with a pull-up on the
// chip select so the flash stays deselected. Used after the RP2350
// has driven the bus.
void fpga_release_spi_pins(void);

#endif
