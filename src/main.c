// SPDX-License-Identifier: MIT OR Apache-2.0
//
// pico2-ice-usb-dfu: USB firmware for the pico2-ice's RP2350.
//
// It starts the FPGA's clock and boots the FPGA from its flash, then
// serves USB: two serial ports bridged to UARTs wired to the FPGA
// (uart_bridge.c) and DFU to program the FPGA (dfu.c). Everything runs
// in this one loop; only the UARTs' receive side uses interrupts.

#include "dfu.h"
#include "fpga.h"
#include "fpga_cram.h"
#include "tusb.h"
#include "uart_bridge.h"

int main(void)
{
    fpga_init();
    fpga_cram_init();
    uart_bridge_init();
    const tusb_rhport_init_t usb_device = {
        .role = TUSB_ROLE_DEVICE,
        .speed = TUSB_SPEED_FULL,
    };
    tusb_init(0, &usb_device);

    while (true) {
        tud_task();
        uart_bridge_task();
        dfu_task();
    }
}
