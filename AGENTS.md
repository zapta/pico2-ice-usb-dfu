# AGENTS.md

The spec for AI agents (and people) changing this repo. Read it before changing anything; keep it true when you change the code.

## What this is

Firmware for the RP2350 on the pico2-ice board (RP2350B + Lattice iCE40UP5K FPGA + 4 MB SPI flash). It makes the board one USB device with:

- DFU 1.1 (interface 4) with two alternate settings: **0 Flash** (download writes the FPGA's flash from address 0, upload reads it back; afterwards the FPGA starts from flash) and **1 CRAM** (download loads a bitstream into the FPGA directly; no upload).
- Two CDC ACM serial ports, **UART A** (interfaces 2–3, `uart0`) and **UART B** (interfaces 0–1, `uart1`), each bridged to a UART wired to the FPGA. UART B comes first, as on the board's earlier DFU firmware, so tools that know the board (the `pico2-ice-dfu` board file in `logix-ide-examples/`) find UART A on interface 2 with either firmware.

It is a standalone project: no compatibility with the pico-ice SDK, its firmware or its USB IDs is wanted. Users install it as a UF2 file and program the FPGA with standard DFU tools such as `dfu-util`; nothing in it is specific to any particular host tool, and it must stay that way.

## Layout

One job per file; each `.c` has a `.h` saying what it offers.

- `src/board.h`: every pin number and board fact. No other file names a GPIO number.
- `src/fpga.c`: the FPGA's reset (CRESET), done (CDONE), its 12 MHz clock (GPOUT0 on GPIO 21, the crystal divided by 1), starting it from flash, and handing the SPI pins back to the FPGA.
- `src/fpga_flash.c`: the flash over the RP2350's `spi0` (read, 4 KB sector erase, 256-byte page program, with timeouts; chip select stays high at least 1 µs between commands, since the flash ignores a command whose CS pulse is under 50 ns). The FPGA is held in reset while the RP2350 uses the bus.
- `src/fpga_cram.c` + `src/fpga_cram.pio`: the iCE40 SPI slave configuration sequence (Lattice TN1248). PIO drives clock (GPIO 6) and data (GPIO 4) because data goes out on the pin that is the RP2350's SPI RX.
- `src/dfu.c`: TinyUSB's DFU callbacks. A *session* is one download or upload; block 0 starts one. Each block is handled synchronously inside its callback and reported with `tud_dfu_finish_flashing()`. Flash writes erase each sector when reached, then program and read back every page (`DFU_STATUS_ERR_VERIFY` on a mismatch). A session also ends on abort, detach or 2 s without requests, and the FPGA starts again. A CRAM download, or a flash download whose first block has the iCE40 sync word (a bitstream), fails with `DFU_STATUS_ERR_FIRMWARE` when the FPGA doesn't start.
- `src/uart_bridge.c`: interrupt-driven UART receive into a 4 KB ring per port; the main loop moves data both ways. Line coding from the host sets baud rate and format. 1200 baud restarts into the RP2350's USB boot loader (`reset_usb_boot`).
- `src/status_led.c`: the RP2350's RGB LED (D2) shows the state in steady, dim colors (amber: no host; green: mounted; blue: a DFU session; red: the last download failed), each color a PWM channel with its output inverted (the LED is active low). `main.c`'s TinyUSB mount and suspend callbacks and `dfu.c`'s sessions set it. The levels are at the top of the file.
- `src/usb_descriptors.c`: device, configuration, string and BOS descriptors, and the Microsoft OS 2.0 descriptor that gives the DFU interface WinUSB on Windows. Interface numbers, endpoints and string indexes are the enums at its top.
- `src/tusb_config.h`: TinyUSB settings. `CFG_TUD_DFU_XFER_BUFSIZE` (4096) is the DFU transfer size the descriptor advertises.
- `src/main.c`: init, TinyUSB's mount, unmount, suspend and resume callbacks, then a loop of `tud_task()`, `uart_bridge_task()`, `dfu_task()`. No RTOS, no second core.
- `boards/pico2_ice.h`: pico-sdk board header (RP2350B, 4 MB flash).
- `lib/pico-sdk`, `lib/tinyusb`: pinned submodules (pico-sdk 2.3.1, TinyUSB 0.21.0, which `PICO_TINYUSB_PATH` selects instead of pico-sdk's own copy). Never edit them; to update, move the pin and test on a board.
- `scripts/build.sh`: the one build command, used by CI too.
- `logix-ide-examples/`: Logix IDE example projects for the board with this firmware, each with the board as a custom board (`boards/pico2-ice-dfu.json`, Logix Catalog's board format). A temporary home until the firmware finds a stable one and the board is in Logix Catalog. They aren't part of the firmware or its build, and the firmware stays independent of any host tool. Copies of the board file are the same in every example: change them together.
- `.github/workflows/build.yaml`: CI and pre-releases (below).

## Rules

- **Keep it plain C11 and small.** Warnings are errors (`-Wall -Wextra -Werror`). No dynamic allocation. No blocking waits without a timeout.
- **The USB interface is public.** VID:PID `1209:b1c0` (tinyVision's pico-ice ID), the manufacturer `tinyVision.ai Inc.` (the board's maker), the product name `pico2-ice-dfu` (which tells this firmware apart from tinyVision's, reporting `pico-ice` on the same ID), the interface order, the DFU alternate settings and their meaning, the serial port order and the 1200-baud boot loader request are what users and tools rely on. Change them only on purpose, and update the README in the same change. Raise `USB_BCD_DEVICE` when the USB interface changes.
- **Never leave the FPGA bus driven** when the RP2350 is done with it: `fpga_release_spi_pins()` makes every shared pin an input.
- **Errors go to the host as DFU status codes**, never silently succeed.
- **The pin facts come from the pico2-ice schematic.** Don't guess a pin; say where a new one comes from in `board.h`.
- **Docs:** the README is for users (installing, using, building); this file is for changing the code. Keep both current with the code.

## Building and testing

`scripts/build.sh` needs `cmake`, a host C compiler (pico-sdk builds `picotool` from source) and `arm-none-eabi-gcc`. The output is `build/pico2-ice-usb-dfu.uf2`.

There are no unit tests; CI only proves it builds. Before a pre-release is marked Latest, try on a board:

1. Install the UF2; `dfu-util -l` shows `1209:b1c0` with alternate settings `Flash` and `CRAM`, and two serial ports appear.
2. `dfu-util -a 0 -D design.bin` programs the flash and the design runs; it still runs after a power cycle.
3. `dfu-util -a 0 -U back.bin` reads 4 MB whose start equals `design.bin`.
4. `dfu-util -a 1 -D other.bin` runs another design; a power cycle brings back the flash's.
5. A design that echoes on both UARTs echoes on both ports at once, at several baud rates.
6. Opening a port at 1200 baud brings up the `RP2350` drive.
7. D2 is dim green when connected, blue during a download, red after a failed one (such as a CRAM download of a file that isn't a bitstream), and amber when the USB cable goes to a charger.

## CI and releases

`.github/workflows/build.yaml` builds on pull requests (no release), on pushes to `main`, daily at 00:00 UTC and by hand. Publishing:

- The tag is the UTC date, `yyyy-mm-dd`; the file is `pico2-ice-usb-dfu-yyyymmdd.uf2`, with `SHA256SUMS` and `BUILD-INFO.json`. The version people see is `yyyy.mm.dd`, built into the UF2 (`picotool info`).
- A push or a manual run replaces the day's pre-release. The daily run publishes only when the day has no release yet. A stable release is never replaced or deleted.
- The newest 5 pre-releases are kept; older ones are deleted.
- **Latest** is set by hand: a maintainer marks a pre-release that was tried on a board (the list above) as a stable release and Latest. The workflow never sets Latest.
- The release text, written by the workflow, has the install steps; change them there when installing changes.
