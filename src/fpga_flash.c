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
uint8_t fpga_flash_sr1(void);
uint8_t fpga_flash_sr1(void) { uint8_t c = 0x05, v; select(); spi_write_blocking(BOARD_SPI, &c, 1); spi_read_blocking(BOARD_SPI, 0, &v, 1); deselect(); return v; }
static uint8_t sr1(void)
{
    uint8_t c = 0x05, v;
    select(); spi_write_blocking(BOARD_SPI, &c, 1); spi_read_blocking(BOARD_SPI, 0, &v, 1); deselect();
    return v;
}
static void rd4(uint32_t a, uint8_t *o) { fpga_flash_read(a, o, 4); }
size_t fpga_flash_diag(uint8_t *out)
{
    size_t n = 0;
    uint8_t c;
    out[n++] = 0xA0; out[n++] = sr1();
    command(0x04); out[n++] = sr1();                       // WRDI
    c = 0x04; select(); spi_write_blocking(BOARD_SPI, &c, 1); sleep_us(2); deselect(); sleep_us(2);
    out[n++] = sr1();                                      // WRDI, slow CS
    out[n++] = (uint8_t)gpio_get(BOARD_SPI_CS_PIN);
    out[n++] = (uint8_t)gpio_get_out_level(BOARD_SPI_CS_PIN);
    out[n++] = (uint8_t)gpio_get_dir(BOARD_SPI_CS_PIN);
    out[n++] = (uint8_t)gpio_get_function(BOARD_SPI_CS_PIN);
    spi_set_baudrate(BOARD_SPI, 1000000);
    command(0x04); out[n++] = sr1();                       // WRDI at 1 MHz
    command(0x06); out[n++] = sr1();                       // WREN at 1 MHz
    spi_set_baudrate(BOARD_SPI, SPI_HZ);
    out[n++] = 0xA1;
    rd4(0x3FF000, out + n); n += 4;
    command(CMD_WRITE_ENABLE); out[n++] = sr1();
    select(); command_with_address(CMD_SECTOR_ERASE, 0x3FF000); deselect();
    out[n++] = sr1(); out[n++] = sr1();
    sleep_ms(500);
    out[n++] = sr1();
    rd4(0x3FF000, out + n); n += 4;
    out[n++] = 0xA2;
    uint8_t pat[4] = {0x12, 0x34, 0x56, 0x78};
    command(CMD_WRITE_ENABLE);
    select(); command_with_address(CMD_PAGE_PROGRAM, 0x3FF000); spi_write_blocking(BOARD_SPI, pat, 4); deselect();
    out[n++] = sr1(); sleep_ms(5); out[n++] = sr1();
    rd4(0x3FF000, out + n); n += 4;
    return n;
}
