// SPDX-License-Identifier: MIT OR Apache-2.0
//
// USB DFU (Device Firmware Upgrade 1.1) for the FPGA, with two
// alternate settings:
//
//   alt 0, "Flash": download writes the FPGA's flash from address 0,
//          then restarts the FPGA from it; upload reads the flash back.
//   alt 1, "CRAM":  download loads the bitstream straight into the
//          FPGA and starts it; the flash is left as it is.
//
// The RP2350's own firmware is not reachable over DFU: install it
// with the UF2 boot loader.

#ifndef DFU_H
#define DFU_H

#define DFU_ALT_FLASH 0
#define DFU_ALT_CRAM  1
// A plain number: TinyUSB's descriptor macro pastes it into a name.
#define DFU_ALT_COUNT 2

// Ends a session the host has abandoned. Call often from the main loop.
void dfu_task(void);

#endif
