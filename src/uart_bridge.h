// SPDX-License-Identifier: MIT OR Apache-2.0
//
// Two USB serial ports (CDC ACM), each bridged to one of the RP2350's
// UARTs wired to the FPGA. The host's port settings (baud rate, data
// bits, parity, stop bits) apply to the UART.
//
// Opening a port at 1200 baud restarts the RP2350 into its USB boot
// loader (BOOTSEL), to install new firmware.

#ifndef UART_BRIDGE_H
#define UART_BRIDGE_H

#define UART_BRIDGE_COUNT 2

void uart_bridge_init(void);

// Moves data both ways. Call often from the main loop.
void uart_bridge_task(void);

#endif
