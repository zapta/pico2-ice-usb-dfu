// SPDX-License-Identifier: MIT OR Apache-2.0
//
// pico2-ice-usb-dfu: USB firmware for the pico2-ice's RP2350.
//
// It starts the FPGA's clock and boots the FPGA from its flash, then
// serves USB: two serial ports bridged to UARTs wired to the FPGA
// (uart_bridge.c) and DFU to program the FPGA (dfu.c). Everything runs
// in this one loop; only the UARTs' receive side uses interrupts. The
// RP2350's RGB LED shows the state (status_led.c).

#include "dfu.h"
#include "fpga.h"
#include "fpga_cram.h"
#include "status_led.h"
#include "tusb.h"
#include "uart_bridge.h"

// TinyUSB's device events: whether a computer is using the device.
void tud_mount_cb(void) { status_led_set_host(true); }
void tud_umount_cb(void) { status_led_set_host(false); }
void tud_suspend_cb(bool remote_wakeup_en)
{
    (void)remote_wakeup_en;
    status_led_set_host(false);
}
void tud_resume_cb(void) { status_led_set_host(tud_mounted()); }

int main(void)
{
    status_led_init();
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
