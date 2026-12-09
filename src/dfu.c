// SPDX-License-Identifier: MIT OR Apache-2.0
//
// TinyUSB runs the DFU state machine and calls the tud_dfu_*_cb
// functions below. Each block is handled synchronously, inside its
// callback, and reported with tud_dfu_finish_flashing().
//
// A session is one download or one upload. While it runs, the FPGA is
// held in reset (the RP2350 owns the shared SPI bus). It ends at the
// manifestation step (download), at a short read (upload), when the
// host aborts or detaches, or after SESSION_IDLE_MS without a request;
// then the FPGA starts again: from the flash, or with the CRAM
// bitstream just loaded.

#include "dfu.h"

#include <string.h>

#include "board.h"
#include "fpga.h"
#include "fpga_cram.h"
#include "fpga_flash.h"
#include "pico/time.h"
#include "tusb.h"

#define SESSION_IDLE_MS 2000

typedef enum {
    SESSION_NONE,
    SESSION_FLASH_DOWNLOAD,
    SESSION_FLASH_UPLOAD,
    SESSION_CRAM_DOWNLOAD,
} session_t;

static session_t session = SESSION_NONE;
static uint32_t offset;            // bytes written or read so far
static bool flash_bitstream;       // the flash download is an FPGA bitstream
static absolute_time_t last_request;

// Each page written is read back into this, to verify it.
uint8_t diag_fail[24];
static uint8_t verify_buffer[FPGA_FLASH_PAGE_SIZE];

// An iCE40 bitstream has its sync word near its start, after a short
// comment (Lattice TN1248).
static const uint8_t ICE40_SYNC[] = {0x7E, 0xAA, 0x99, 0x7E};

static bool has_ice40_sync(const uint8_t *data, uint32_t len)
{
    for (uint32_t i = 0; i + sizeof ICE40_SYNC <= len; i++) {
        if (memcmp(data + i, ICE40_SYNC, sizeof ICE40_SYNC) == 0) {
            return true;
        }
    }
    return false;
}

// --- Sessions ---

// Ends the current session and starts the FPGA from the flash.
// Returns true when the FPGA started.
static bool end_session(void)
{
    session_t ended = session;
    session = SESSION_NONE;
    switch (ended) {
    case SESSION_FLASH_DOWNLOAD:
    case SESSION_FLASH_UPLOAD:
        fpga_flash_close();
        return fpga_boot_from_flash();
    case SESSION_CRAM_DOWNLOAD:
        if (fpga_cram_close()) {
            return true;
        }
        // The bitstream didn't start: fall back to the flash's design.
        fpga_boot_from_flash();
        return false;
    case SESSION_NONE:
        break;
    }
    return true;
}

static void start_session(session_t s)
{
    end_session();
    session = s;
    offset = 0;
    if (s == SESSION_CRAM_DOWNLOAD) {
        fpga_cram_open();
    } else {
        fpga_flash_open();
    }
}

void dfu_task(void)
{
    if (session != SESSION_NONE &&
        absolute_time_diff_us(last_request, get_absolute_time()) > SESSION_IDLE_MS * 1000) {
        end_session();
    }
}

// --- Flash ---

static uint8_t write_flash(const uint8_t *data, uint32_t len)
{
    if (offset + len > BOARD_FLASH_SIZE) {
        return DFU_STATUS_ERR_ADDRESS;
    }
    while (len > 0) {
        // One page program at most, never across a page boundary.
        uint32_t room = FPGA_FLASH_PAGE_SIZE - offset % FPGA_FLASH_PAGE_SIZE;
        uint32_t n = len < room ? len : room;

        if (offset % FPGA_FLASH_SECTOR_SIZE == 0 && !fpga_flash_erase_sector(offset)) {
            return DFU_STATUS_ERR_ERASE;
        }
        if (!fpga_flash_program_page(offset, data, n)) {
            return DFU_STATUS_ERR_WRITE;
        }
        fpga_flash_read(offset, verify_buffer, n);
        if (memcmp(verify_buffer, data, n) != 0) {
            diag_fail[0] = 0xF0; diag_fail[1] = (uint8_t)(offset >> 8); diag_fail[2] = (uint8_t)offset;
            diag_fail[3] = (uint8_t)n; diag_fail[4] = (uint8_t)len; diag_fail[5] = (uint8_t)(len >> 8);
            memcpy(diag_fail + 6, data, 8); memcpy(diag_fail + 14, verify_buffer, 8);
            diag_fail[22] = fpga_flash_sr1();
            return DFU_STATUS_ERR_VERIFY;
        }
        offset += n;
        data += n;
        len -= n;
    }
    return DFU_STATUS_OK;
}

// --- TinyUSB callbacks ---

uint32_t tud_dfu_get_timeout_cb(uint8_t alt, uint8_t state)
{
    (void)alt;
    (void)state;
    // Every block is handled before the next request is answered, so
    // the host can ask again at once.
    return 0;
}

void tud_dfu_download_cb(uint8_t alt, uint16_t block_num, uint8_t const *data, uint16_t length)
{
    last_request = get_absolute_time();
    session_t wanted = alt == DFU_ALT_CRAM ? SESSION_CRAM_DOWNLOAD : SESSION_FLASH_DOWNLOAD;
    if (block_num == 0 || session != wanted) {
        start_session(wanted);
    }

    uint8_t status = DFU_STATUS_OK;
    if (session == SESSION_FLASH_DOWNLOAD && offset == 0) {
        flash_bitstream = has_ice40_sync(data, length);
    }
    if (session == SESSION_CRAM_DOWNLOAD) {
        fpga_cram_write(data, length);
        offset += length;
    } else {
        status = write_flash(data, length);
    }

    if (status != DFU_STATUS_OK) {
        end_session();
    }
    tud_dfu_finish_flashing(status);
}

void tud_dfu_manifest_cb(uint8_t alt)
{
    (void)alt;
    last_request = get_absolute_time();
    bool must_start = session == SESSION_CRAM_DOWNLOAD
                   || (session == SESSION_FLASH_DOWNLOAD && flash_bitstream);
    bool started = end_session();
    // A CRAM download is only a bitstream, and a flash download that
    // starts like one is one: if the FPGA doesn't start, it's an error.
    // Other flash data (such as data for the design) succeeds anyway.
    tud_dfu_finish_flashing(must_start && !started ? DFU_STATUS_ERR_FIRMWARE : DFU_STATUS_OK);
}

uint16_t tud_dfu_upload_cb(uint8_t alt, uint16_t block_num, uint8_t *data, uint16_t length)
{
    last_request = get_absolute_time();
    if (alt != DFU_ALT_FLASH) {
        if (block_num != 0) return 0;
        start_session(SESSION_FLASH_UPLOAD);
        memcpy(data, diag_fail, 24); uint16_t n = 24 + (uint16_t)fpga_flash_diag(data + 24);
        end_session();
        return n;
    }
    if (block_num == 0 || session != SESSION_FLASH_UPLOAD) {
        start_session(SESSION_FLASH_UPLOAD);
    }

    uint32_t n = BOARD_FLASH_SIZE - offset;
    if (n > length) {
        n = length;
    }
    fpga_flash_read(offset, data, n);
    offset += n;
    if (n < length) {
        end_session();  // a short block tells the host it's the end
    }
    return (uint16_t)n;
}

void tud_dfu_abort_cb(uint8_t alt)
{
    (void)alt;
    end_session();
}

void tud_dfu_detach_cb(void)
{
    end_session();
}
