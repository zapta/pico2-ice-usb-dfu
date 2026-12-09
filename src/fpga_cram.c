// SPDX-License-Identifier: MIT OR Apache-2.0
//
// The sequence follows Lattice's iCE40 Programming and Configuration
// guide (TN1248), SPI slave configuration.

#include "fpga_cram.h"

#include "board.h"
#include "fpga.h"
#include "fpga_cram.pio.h"
#include "hardware/clocks.h"
#include "hardware/gpio.h"
#include "hardware/pio.h"
#include "pico/time.h"

#define CRAM_CLOCK_HZ       10000000u
#define PIO_CYCLES_PER_BIT  4

// The FPGA needs at least 1200 us after reset to clear its memory.
#define CLEAR_TIME_US       1300
// After the bitstream, CDONE should rise within a few clocks; more
// clocks then start the design (49 or more, TN1248).
#define MAX_BYTES_UNTIL_DONE 13
#define BYTES_AFTER_DONE    7

static PIO pio = pio0;
static uint sm;
static uint program_offset;

void fpga_cram_init(void)
{
    sm = pio_claim_unused_sm(pio, true);
    program_offset = pio_add_program(pio, &fpga_cram_program);
}

static void start_state_machine(void)
{
    pio_sm_config c = fpga_cram_program_get_default_config(program_offset);
    sm_config_set_out_pins(&c, BOARD_SPI_TO_RP_PIN, 1);
    sm_config_set_sideset_pins(&c, BOARD_SPI_SCK_PIN);
    sm_config_set_out_shift(&c, false, true, 8);  // MSB first, autopull bytes
    sm_config_set_fifo_join(&c, PIO_FIFO_JOIN_TX);
    sm_config_set_clkdiv(&c, (float)clock_get_hz(clk_sys) / (CRAM_CLOCK_HZ * PIO_CYCLES_PER_BIT));

    pio_gpio_init(pio, BOARD_SPI_TO_RP_PIN);
    pio_gpio_init(pio, BOARD_SPI_SCK_PIN);
    pio_sm_set_pins_with_mask(pio, sm, 1u << BOARD_SPI_SCK_PIN,
                              (1u << BOARD_SPI_SCK_PIN) | (1u << BOARD_SPI_TO_RP_PIN));
    pio_sm_set_pindirs_with_mask(pio, sm, (1u << BOARD_SPI_SCK_PIN) | (1u << BOARD_SPI_TO_RP_PIN),
                                 (1u << BOARD_SPI_SCK_PIN) | (1u << BOARD_SPI_TO_RP_PIN));
    pio_sm_init(pio, sm, program_offset, &c);
    pio_sm_set_enabled(pio, sm, true);
}

static void stop_state_machine(void)
{
    pio_sm_set_enabled(pio, sm, false);
    pio_sm_clear_fifos(pio, sm);
    fpga_release_spi_pins();
}

static void send_byte(uint8_t b)
{
    pio_sm_put_blocking(pio, sm, (uint32_t)b << 24);
}

// Waits until the state machine has sent every queued bit.
static void wait_until_sent(void)
{
    uint32_t stall = 1u << (PIO_FDEBUG_TXSTALL_LSB + sm);
    while (!pio_sm_is_tx_fifo_empty(pio, sm)) {
    }
    pio->fdebug = stall;  // clear, then wait for the next stall
    while (!(pio->fdebug & stall)) {
    }
}

static void set_chip_select(bool level)
{
    gpio_put(BOARD_SPI_CS_PIN, level);
}

void fpga_cram_open(void)
{
    fpga_hold_reset();

    // The flash shares the bus and sees the same chip select: holding
    // its data input high makes every byte it receives 0xFF, which it
    // ignores, and it never drives its output.
    gpio_init(BOARD_SPI_TO_FLASH_PIN);
    gpio_pull_up(BOARD_SPI_TO_FLASH_PIN);

    gpio_init(BOARD_SPI_CS_PIN);
    set_chip_select(0);
    gpio_set_dir(BOARD_SPI_CS_PIN, GPIO_OUT);
    start_state_machine();

    // Chip select low when reset ends: SPI slave mode.
    sleep_us(2);
    gpio_put(BOARD_FPGA_CRESET_PIN, 1);
    sleep_us(CLEAR_TIME_US);

    // 8 clocks with chip select high, then select the FPGA again.
    set_chip_select(1);
    send_byte(0x00);
    wait_until_sent();
    set_chip_select(0);
}

void fpga_cram_write(const uint8_t *data, size_t len)
{
    for (size_t i = 0; i < len; i++) {
        send_byte(data[i]);
    }
}

bool fpga_cram_close(void)
{
    wait_until_sent();
    set_chip_select(1);

    bool done = false;
    for (int i = 0; i < MAX_BYTES_UNTIL_DONE && !done; i++) {
        send_byte(0x00);
        wait_until_sent();
        done = fpga_is_configured();
    }
    if (done) {
        for (int i = 0; i < BYTES_AFTER_DONE; i++) {
            send_byte(0x00);
        }
        wait_until_sent();
    }

    stop_state_machine();
    if (!done) {
        fpga_hold_reset();
    }
    return done;
}
