// SPDX-License-Identifier: MIT OR Apache-2.0
//
// The RP2350's RGB LED (D2) shows the firmware's state, dimly, in
// steady colors:
//
//   off    no power, or this firmware isn't running
//   amber  powered, but no computer is using the USB device (not
//          connected yet, unplugged from a computer's data lines, or
//          the computer suspended it)
//   green  ready: a computer is connected
//   blue   a DFU download or upload is in progress
//   red    the last download failed; it stays red until a download
//          succeeds or the board restarts
//
// The colors are set by the PWM hardware, so keeping a color costs no
// CPU time; a change is a few register writes that can't wait or fail.

#ifndef STATUS_LED_H
#define STATUS_LED_H

#include <stdbool.h>

// Starts with amber: no computer yet.
void status_led_init(void);

// Whether a computer is using the USB device (mounted and not suspended).
void status_led_set_host(bool connected);

// Whether a DFU download or upload is in progress.
void status_led_set_busy(bool busy);

// Whether the last download failed.
void status_led_set_error(bool failed);

#endif
