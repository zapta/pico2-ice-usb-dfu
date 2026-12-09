// SPDX-License-Identifier: MIT OR Apache-2.0

#include "fpga.h"

#include "board.h"
#include "hardware/clocks.h"
#include "hardware/gpio.h"
#include "pico/time.h"

// How long the FPGA may take to load its configuration from the flash.
// An iCE40UP5K bitstream loads in well under 100 ms.
#define BOOT_TIMEOUT_MS 500

static void release_pin(unsigned pin, bool pull_up)
{
    gpio_init(pin);  // input, SIO function
    gpio_set_pulls(pin, pull_up, false);
}

void fpga_release_spi_pins(void)
{
    release_pin(BOARD_SPI_SCK_PIN, false);
    release_pin(BOARD_SPI_TO_FLASH_PIN, false);
    release_pin(BOARD_SPI_TO_RP_PIN, false);
    release_pin(BOARD_SPI_CS_PIN, true);
}

void fpga_hold_reset(void)
{
    gpio_put(BOARD_FPGA_CRESET_PIN, 0);
    gpio_set_dir(BOARD_FPGA_CRESET_PIN, GPIO_OUT);
}

bool fpga_is_configured(void)
{
    return gpio_get(BOARD_FPGA_CDONE_PIN);
}

bool fpga_boot_from_flash(void)
{
    fpga_hold_reset();
    fpga_release_spi_pins();
    sleep_us(10);

    // With the chip select pulled high at the end of reset, the FPGA
    // reads its configuration from the flash by itself.
    gpio_put(BOARD_FPGA_CRESET_PIN, 1);

    absolute_time_t deadline = make_timeout_time_ms(BOOT_TIMEOUT_MS);
    while (!fpga_is_configured()) {
        if (time_reached(deadline)) {
            fpga_hold_reset();
            return false;
        }
    }
    return true;
}

void fpga_init(void)
{
    // CDONE is open drain: the FPGA pulls it low until it's configured.
    // The pad's default pull-down would fight that, so pull it up.
    gpio_init(BOARD_FPGA_CDONE_PIN);
    gpio_set_pulls(BOARD_FPGA_CDONE_PIN, true, false);
    gpio_init(BOARD_FPGA_CRESET_PIN);
    fpga_hold_reset();

    // The FPGA's clock is the board's crystal (12 MHz), divided by 1:
    // no PLL, so the least jitter.
    clock_gpio_init(BOARD_FPGA_CLOCK_PIN,
                    CLOCKS_CLK_GPOUT0_CTRL_AUXSRC_VALUE_XOSC_CLKSRC,
                    (float)XOSC_HZ / BOARD_FPGA_CLOCK_HZ);

    fpga_boot_from_flash();
}
