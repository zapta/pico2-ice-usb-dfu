# pico2-ice-usb-dfu

[![build](https://img.shields.io/github/actions/workflow/status/zapta/pico2-ice-usb-dfu/build.yaml?branch=main&label=build)](https://github.com/zapta/pico2-ice-usb-dfu/actions/workflows/build.yaml)
[![License: MIT or Apache 2.0](https://img.shields.io/badge/License-MIT%20or%20Apache%202.0-blue)](#license)

> [!IMPORTANT]
> **Not a long-term home.** This repo demonstrates using the pico2-ice board with a DFU bootloader and with [Logix IDE](https://www.openlogix.org/ide/) (see [Logix IDE examples](#logix-ide-examples)). It isn't a long-term, maintained home for this code.

USB firmware for the RP2350 on the [pico2-ice](https://github.com/tinyvision-ai-inc/pico-ice) board, the RP2350B with a Lattice iCE40UP5K FPGA. Install it once on the RP2350, and the board shows up on your computer as one USB device with:

- **DFU**, to program the FPGA with standard tools such as [dfu-util](https://dfu-util.sourceforge.net/): write the FPGA's flash (and read it back), or load a design straight into the FPGA's configuration memory (CRAM) for a quick try.
- **A 12 MHz clock** for the FPGA, from the moment the firmware starts.
- **Two USB serial ports**, each bridged to a UART wired to the FPGA, so a design can talk to the computer on two channels at once, for example one for data and one for debugging.

No driver to install on macOS, Linux or Windows 10 and later.

## Getting the firmware

Download `pico2-ice-usb-dfu-<date>.uf2` from the [release marked **Latest**](https://github.com/zapta/pico2-ice-usb-dfu/releases/latest): it's a build that was tried on a board. Every push to `main`, and a daily build, also make a dated pre-release; those are development builds. The release page has the install steps.

## Installing it

1. Start the RP2350 in its USB boot loader: hold the board's **BOOT** button while you plug in the USB cable (or press **RESET** with **BOOT** held). Once this firmware runs, you can also open either of its serial ports at **1200 baud**, which restarts the board in the boot loader.
2. A USB drive named `RP2350` appears. Copy the `.uf2` file to it.
3. The board restarts with the new firmware.

## Using it

### The USB device

| What | Value |
| --- | --- |
| Vendor and product ID | `1209:b1c0`, the pico-ice's ID, which [pid.codes](https://pid.codes/1209/B1C0/) assigns to tinyVision.ai |
| Manufacturer | `tinyVision.ai Inc.`, the board's maker, as in tinyVision's own firmware |
| Product name | `pico2-ice-dfu` (tinyVision's own firmware reports `pico-ice`) |
| Serial number | the RP2350's unique ID |
| Interfaces 0–1 | serial port **UART B** |
| Interfaces 2–3 | serial port **UART A** |
| Interface 4 | DFU, alternate settings 0 **Flash** and 1 **CRAM** |

### Programming the FPGA

Write a bitstream to the FPGA's flash, then start the FPGA from it (the design stays after a power cycle):

```bash
dfu-util -d 1209:b1c0 -a 0 -D top.bin
```

Load a bitstream straight into the FPGA, without touching the flash (lost at power off):

```bash
dfu-util -d 1209:b1c0 -a 1 -D top.bin
```

Read the whole flash (4 MB) back to a file:

```bash
dfu-util -d 1209:b1c0 -a 0 -U flash.bin
```

With several boards plugged in, pick one by its serial number with `-S <serial>` (`dfu-util -l` lists them).

DFU reports errors as DFU errors, so `dfu-util` fails when something goes wrong: a file larger than the flash, an erase or write that doesn't finish, a page that doesn't read back as written, or a bitstream the FPGA doesn't start: in CRAM (the FPGA then starts from the flash again), or written to the flash (data that isn't a bitstream, with no iCE40 sync word near its start, can be written to the flash without starting). During a download the FPGA is held in reset; afterwards it starts again.

### The serial ports

| Port | RP2350 UART | Data from the FPGA (FPGA's TX) | Data to the FPGA (FPGA's RX) |
| --- | --- | --- | --- |
| UART A (interfaces 2–3) | `uart0` | FPGA pin 11 (RP2350 GPIO 29) | FPGA pin 9 (RP2350 GPIO 28) |
| UART B (interfaces 0–1) | `uart1` | FPGA pin 23 (RP2350 GPIO 25) | FPGA pin 26 (RP2350 GPIO 24) |

The settings your computer opens a port with (baud rate, data bits, parity, stop bits) are the UART's; the default is 115200 8N1. There is no flow control. Opening a port at 1200 baud restarts the board in its USB boot loader instead.

How the ports are named:

- **macOS:** two `/dev/cu.usbmodem…` ports; the one whose name ends with the higher number is UART A.
- **Linux:** `/dev/ttyACM<n>`; `/dev/serial/by-id/` names each one with its interface number (`-if02` UART A, `-if00` UART B).
- **Windows:** two COM ports; Device Manager shows which interface (`MI_02` UART A, `MI_00` UART B) each one is.

### The status LED

The RP2350's RGB LED (D2) shows the firmware's state, dimly, in steady colors:

| D2 | Meaning |
|---|---|
| Off | No power |
| Amber | Powered, but no computer is using the board (not connected yet, or suspended) |
| Green | Ready: a computer is connected |
| Blue | A DFU download or upload is in progress |
| Red | The last download failed; it stays red until a download succeeds or the board restarts |

The other RGB LED (D4) is the FPGA's: designs drive it.

### The FPGA's clock

The RP2350 gives the FPGA a 12 MHz clock on its GPIO 21 (`ICE_CLK`, the FPGA's pin 35): the board's crystal, with no PLL, so it's there as soon as the firmware starts and has little jitter.

12 MHz is the clock of most iCE40 boards (the UPduino, the iCESugar, the Alhambra II, the older pico-ice's default firmware), so their designs need only new pins, and it leaves room for designs that don't reach higher speeds. A design that needs more can multiply it with the FPGA's PLL (pin 35 is the PLL's clock input) or use the FPGA's own 48 MHz oscillator (`SB_HFOSC`). Other pico2-ice firmware differs: the pico-ice SDK's default is 48 MHz (`ICE_FPGA_DEFAULT_FREQUENCY`), and the board's MicroPython firmware gives no clock until a script starts one.

### Linux permissions

Serial ports work as they are for users in the `dialout` (or `uucp`) group. For DFU without `sudo`, add a udev rule:

```bash
echo 'SUBSYSTEM=="usb", ATTR{idVendor}=="1209", ATTR{idProduct}=="b1c0", MODE="0666"' | sudo tee /etc/udev/rules.d/99-pico2-ice-usb-dfu.rules
sudo udevadm control --reload-rules && sudo udevadm trigger
```

## Logix IDE examples

[`logix-ide-examples/`](logix-ide-examples) has eight [Logix IDE](https://www.openlogix.org/ide/) examples for the pico2-ice with this firmware: `bare-minimum`, `blinky`, `rgb-led`, `rgb-fade`, `serial`, `debug-demo`, `serial-and-debug` and `forth-engine`. Each one is a Logix IDE project with the board as a custom board, `boards/pico2-ice-dfu.json`, so it works without the board being in Logix IDE's list of supported boards. To try one, copy its folder and open it in Logix IDE; Upload programs the board through this firmware's DFU interface.

This is a temporary place for them, and for this firmware, until the firmware finds a stable home and the board is added to [Logix Catalog](https://github.com/openlogix/logix-catalog), the supported boards of Open Logix tools.

## Building it

You need `cmake`, a host C compiler and the [Arm GNU toolchain](https://developer.arm.com/downloads/-/arm-gnu-toolchain-downloads) (`arm-none-eabi-gcc`) on your `PATH`. Then:

```bash
git clone --recurse-submodules https://github.com/zapta/pico2-ice-usb-dfu.git
cd pico2-ice-usb-dfu
scripts/build.sh
```

The firmware is `build/pico2-ice-usb-dfu.uf2`. The Raspberry Pi [pico-sdk](https://github.com/raspberrypi/pico-sdk) and [TinyUSB](https://github.com/hathach/tinyusb) are pinned as submodules in `lib/`.

## Changing it

The code is small and laid out one job per file (see [AGENTS.md](AGENTS.md), which also guides AI agents that change it):

| File | What it does |
| --- | --- |
| `src/main.c` | Starts everything and runs the main loop. |
| `src/board.h` | Every pin and board fact, in one place. |
| `src/fpga.c` | The FPGA's reset, clock and start from flash. |
| `src/fpga_flash.c` | The FPGA's SPI flash: read, erase, write. |
| `src/fpga_cram.c`, `src/fpga_cram.pio` | Loading a bitstream into the FPGA's CRAM. |
| `src/dfu.c` | DFU: the Flash and CRAM alternate settings. |
| `src/uart_bridge.c` | The two USB serial ports and their UARTs. |
| `src/usb_descriptors.c` | What the device tells the host, including the Windows driver descriptor. |
| `src/tusb_config.h` | TinyUSB's settings. |
| `boards/pico2_ice.h` | The pico-sdk board definition. |

## Releases

The [build workflow](.github/workflows/build.yaml) builds the firmware on every pull request and push, daily at 00:00 UTC, and when started by hand. A push to `main` or a manual run publishes the day's pre-release, tagged with the date (`yyyy-mm-dd`) and replacing that day's earlier one; the daily build publishes only on a day that has none yet. The newest 5 pre-releases are kept. Now and then, a pre-release that was tried on a board is marked stable and **Latest** by hand; stable releases are never deleted.

## License

MIT or Apache 2.0, at your option: see [LICENSE-MIT](LICENSE-MIT) and [LICENSE-APACHE](LICENSE-APACHE). The submodules in `lib/` keep their own licenses.
