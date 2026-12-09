// SPDX-License-Identifier: MIT OR Apache-2.0

#include "fpga_flash.h"

#include "board.h"
#include "fpga.h"
#include "hardware/gpio.h"
#include "hardware/spi.h"
#include "pico/time.h"

#define SPI_HZ 10000000u

// W25Q32 commands
#define CMD_PAGE_PROGRAM    0x02
#define CMD_READ_DATA       0x03
#define CMD_READ_STATUS1    0x05
#define CMD_WRITE_ENABLE    0x06
#define CMD_SECTOR_ERASE    0x20
#define CMD_RELEASE_POWER_DOWN 0xAB

#define STATUS1_BUSY        0x01

// Worst cases from the W25Q32 datasheet, with some margin.
#define ERASE_TIMEOUT_MS    500
#define PROGRAM_TIMEOUT_MS  10

static void select(void)   { gpio_put(BOARD_SPI_CS_PIN, 0); }
static void deselect(void) { gpio_put(BOARD_SPI_CS_PIN, 1); }

static void command(uint8_t cmd)
{
    select();
    spi_write_blocking(BOARD_SPI, &cmd, 1);
    deselect();
}

static void command_with_address(uint8_t cmd, uint32_t addr)
{
    uint8_t header[4] = { cmd, (uint8_t)(addr >> 16), (uint8_t)(addr >> 8), (uint8_t)addr };
    spi_write_blocking(BOARD_SPI, header, sizeof header);
}

static bool wait_while_busy(uint32_t timeout_ms)
{
    absolute_time_t deadline = make_timeout_time_ms(timeout_ms);
    uint8_t cmd = CMD_READ_STATUS1;
    uint8_t status;
    do {
        select();
        spi_write_blocking(BOARD_SPI, &cmd, 1);
        spi_read_blocking(BOARD_SPI, 0x00, &status, 1);
        deselect();
        if (!(status & STATUS1_BUSY)) {
            return true;
        }
    } while (!time_reached(deadline));
    return false;
}

void fpga_flash_open(void)
{
    fpga_hold_reset();

    gpio_init(BOARD_SPI_CS_PIN);
    gpio_put(BOARD_SPI_CS_PIN, 1);
    gpio_set_dir(BOARD_SPI_CS_PIN, GPIO_OUT);

    spi_init(BOARD_SPI, SPI_HZ);
    spi_set_format(BOARD_SPI, 8, SPI_CPOL_0, SPI_CPHA_0, SPI_MSB_FIRST);
    gpio_set_function(BOARD_SPI_SCK_PIN, GPIO_FUNC_SPI);
    gpio_set_function(BOARD_SPI_TO_FLASH_PIN, GPIO_FUNC_SPI);
    gpio_set_function(BOARD_SPI_TO_RP_PIN, GPIO_FUNC_SPI);

    // An FPGA design may have put the flash in power-down mode.
    command(CMD_RELEASE_POWER_DOWN);
    sleep_us(5);
}

void fpga_flash_close(void)
{
    spi_deinit(BOARD_SPI);
    fpga_release_spi_pins();
}

void fpga_flash_read(uint32_t addr, uint8_t *buf, size_t len)
{
    select();
    command_with_address(CMD_READ_DATA, addr);
    spi_read_blocking(BOARD_SPI, 0x00, buf, len);
    deselect();
}

bool fpga_flash_erase_sector(uint32_t addr)
{
    command(CMD_WRITE_ENABLE);
    select();
    command_with_address(CMD_SECTOR_ERASE, addr);
    deselect();
    return wait_while_busy(ERASE_TIMEOUT_MS);
}

bool fpga_flash_program_page(uint32_t addr, const uint8_t *data, size_t len)
{
    command(CMD_WRITE_ENABLE);
    select();
    command_with_address(CMD_PAGE_PROGRAM, addr);
    spi_write_blocking(BOARD_SPI, data, len);
    deselect();
    return wait_while_busy(PROGRAM_TIMEOUT_MS);
}

// DIAGNOSTIC ONLY (branch diag-flash-status, never merged).
size_t fpga_flash_diag(uint8_t *out)
{
    uint8_t c;
    c = 0x9F; select(); spi_write_blocking(BOARD_SPI, &c, 1); spi_read_blocking(BOARD_SPI, 0, out, 3); deselect();
    c = 0x05; select(); spi_write_blocking(BOARD_SPI, &c, 1); spi_read_blocking(BOARD_SPI, 0, out + 3, 1); deselect();
    c = 0x35; select(); spi_write_blocking(BOARD_SPI, &c, 1); spi_read_blocking(BOARD_SPI, 0, out + 4, 1); deselect();
    c = 0x15; select(); spi_write_blocking(BOARD_SPI, &c, 1); spi_read_blocking(BOARD_SPI, 0, out + 5, 1); deselect();
    command(CMD_WRITE_ENABLE);
    c = 0x05; select(); spi_write_blocking(BOARD_SPI, &c, 1); spi_read_blocking(BOARD_SPI, 0, out + 6, 1); deselect();
    command(0x04);
    c = 0x05; select(); spi_write_blocking(BOARD_SPI, &c, 1); spi_read_blocking(BOARD_SPI, 0, out + 7, 1); deselect();
    return 8;
}
