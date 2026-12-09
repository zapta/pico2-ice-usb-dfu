// SPDX-License-Identifier: MIT OR Apache-2.0
//
// What the board tells the host about itself over USB.
//
//   interfaces 0-1: serial port "UART B" (CDC ACM)
//   interfaces 2-3: serial port "UART A" (CDC ACM)
//
// UART B comes first, as on the board's earlier DFU firmware, so tools
// that know the board find UART A on interface 2 with either firmware.
//   interface 4:    DFU, alternate settings "Flash" and "CRAM"
//
// A Microsoft OS 2.0 descriptor makes Windows give the DFU interface
// the WinUSB driver by itself, so tools such as dfu-util work there
// with no driver to install. The serial ports use the OS's own driver
// everywhere.

#include <string.h>

#include "dfu.h"
#include "pico/unique_id.h"
#include "tusb.h"

// The pico-ice's VID/PID, which pid.codes assigns to tinyVision.ai
// (https://pid.codes/1209/B1C0/). Its own SDK firmware reports the
// product name "pico-ice"; this one reports "pico2-ice-dfu", so tools
// can tell them apart.
#define USB_VID         0x1209
#define USB_PID         0xB1C0
#define USB_BCD_DEVICE  0x0500

enum {
    ITF_UART_B_CTRL = 0,
    ITF_UART_B_DATA,
    ITF_UART_A_CTRL,
    ITF_UART_A_DATA,
    ITF_DFU,
    ITF_COUNT,
};

enum {
    STR_LANGID = 0,
    STR_MANUFACTURER,
    STR_PRODUCT,
    STR_SERIAL,
    STR_UART_A,
    STR_UART_B,
    STR_DFU_FLASH,  // one string per DFU alternate setting, in order
    STR_DFU_CRAM,
};

#define EP_UART_B_NOTIFY 0x81
#define EP_UART_B_OUT    0x02
#define EP_UART_B_IN     0x82
#define EP_UART_A_NOTIFY 0x83
#define EP_UART_A_OUT    0x04
#define EP_UART_A_IN     0x84

// Vendor request code the host uses to fetch the MS OS 2.0 descriptor.
#define VENDOR_REQUEST_MICROSOFT 1

// --- Device ---

static const tusb_desc_device_t device_descriptor = {
    .bLength            = sizeof(tusb_desc_device_t),
    .bDescriptorType    = TUSB_DESC_DEVICE,
    .bcdUSB             = 0x0210,  // 2.1: has a BOS descriptor
    // Interface Association Descriptors (several functions)
    .bDeviceClass       = TUSB_CLASS_MISC,
    .bDeviceSubClass    = MISC_SUBCLASS_COMMON,
    .bDeviceProtocol    = MISC_PROTOCOL_IAD,
    .bMaxPacketSize0    = CFG_TUD_ENDPOINT0_SIZE,
    .idVendor           = USB_VID,
    .idProduct          = USB_PID,
    .bcdDevice          = USB_BCD_DEVICE,
    .iManufacturer      = STR_MANUFACTURER,
    .iProduct           = STR_PRODUCT,
    .iSerialNumber      = STR_SERIAL,
    .bNumConfigurations = 1,
};

const uint8_t *tud_descriptor_device_cb(void)
{
    return (const uint8_t *)&device_descriptor;
}

// --- Configuration ---

#define DFU_ATTRIBUTES (DFU_ATTR_CAN_DOWNLOAD | DFU_ATTR_CAN_UPLOAD | DFU_ATTR_MANIFESTATION_TOLERANT)
#define DFU_DETACH_TIMEOUT_MS 1000

#define CONFIG_TOTAL_LEN \
    (TUD_CONFIG_DESC_LEN + 2 * TUD_CDC_DESC_LEN + TUD_DFU_DESC_LEN(DFU_ALT_COUNT))

static const uint8_t configuration_descriptor[] = {
    TUD_CONFIG_DESCRIPTOR(1, ITF_COUNT, 0, CONFIG_TOTAL_LEN, 0x00, 500),
    TUD_CDC_DESCRIPTOR(ITF_UART_B_CTRL, STR_UART_B, EP_UART_B_NOTIFY, 8,
                       EP_UART_B_OUT, EP_UART_B_IN, CFG_TUD_CDC_EP_BUFSIZE),
    TUD_CDC_DESCRIPTOR(ITF_UART_A_CTRL, STR_UART_A, EP_UART_A_NOTIFY, 8,
                       EP_UART_A_OUT, EP_UART_A_IN, CFG_TUD_CDC_EP_BUFSIZE),
    TUD_DFU_DESCRIPTOR(ITF_DFU, DFU_ALT_COUNT, STR_DFU_FLASH, DFU_ATTRIBUTES,
                       DFU_DETACH_TIMEOUT_MS, CFG_TUD_DFU_XFER_BUFSIZE),
};

const uint8_t *tud_descriptor_configuration_cb(uint8_t index)
{
    (void)index;
    return configuration_descriptor;
}

// --- BOS and Microsoft OS 2.0 ---

#define MS_OS_20_DESC_LEN 0xB2
#define BOS_TOTAL_LEN     (TUD_BOS_DESC_LEN + TUD_BOS_MICROSOFT_OS_DESC_LEN)

static const uint8_t bos_descriptor[] = {
    TUD_BOS_DESCRIPTOR(BOS_TOTAL_LEN, 1),
    TUD_BOS_MS_OS_20_DESCRIPTOR(MS_OS_20_DESC_LEN, VENDOR_REQUEST_MICROSOFT),
};

const uint8_t *tud_descriptor_bos_cb(void)
{
    return bos_descriptor;
}

// WinUSB for the DFU interface, with a device interface GUID so libusb
// (and so dfu-util) finds it. The GUID is this firmware's own.
static const uint8_t ms_os_20_descriptor[] = {
    // Set header: length, type, Windows version (8.1), total length
    U16_TO_U8S_LE(0x000A), U16_TO_U8S_LE(MS_OS_20_SET_HEADER_DESCRIPTOR),
    U32_TO_U8S_LE(0x06030000), U16_TO_U8S_LE(MS_OS_20_DESC_LEN),

    // Configuration subset header: length, type, configuration index, reserved, length
    U16_TO_U8S_LE(0x0008), U16_TO_U8S_LE(MS_OS_20_SUBSET_HEADER_CONFIGURATION),
    0, 0, U16_TO_U8S_LE(MS_OS_20_DESC_LEN - 0x0A),

    // Function subset header: length, type, first interface, reserved, length
    U16_TO_U8S_LE(0x0008), U16_TO_U8S_LE(MS_OS_20_SUBSET_HEADER_FUNCTION),
    ITF_DFU, 0, U16_TO_U8S_LE(MS_OS_20_DESC_LEN - 0x0A - 0x08),

    // Compatible ID: WINUSB
    U16_TO_U8S_LE(0x0014), U16_TO_U8S_LE(MS_OS_20_FEATURE_COMPATBLE_ID),
    'W', 'I', 'N', 'U', 'S', 'B', 0, 0,
    0, 0, 0, 0, 0, 0, 0, 0,

    // Registry property: DeviceInterfaceGUIDs (REG_MULTI_SZ)
    U16_TO_U8S_LE(MS_OS_20_DESC_LEN - 0x0A - 0x08 - 0x08 - 0x14),
    U16_TO_U8S_LE(MS_OS_20_FEATURE_REG_PROPERTY),
    U16_TO_U8S_LE(0x0007), U16_TO_U8S_LE(0x002A),
    'D', 0, 'e', 0, 'v', 0, 'i', 0, 'c', 0, 'e', 0, 'I', 0, 'n', 0, 't', 0, 'e', 0,
    'r', 0, 'f', 0, 'a', 0, 'c', 0, 'e', 0, 'G', 0, 'U', 0, 'I', 0, 'D', 0, 's', 0, 0, 0,
    U16_TO_U8S_LE(0x0050),
    // {12DC53B3-AE6C-4DDE-BC0F-3B1FEB729102}
    '{', 0, '1', 0, '2', 0, 'D', 0, 'C', 0, '5', 0, '3', 0, 'B', 0, '3', 0, '-', 0,
    'A', 0, 'E', 0, '6', 0, 'C', 0, '-', 0, '4', 0, 'D', 0, 'D', 0, 'E', 0, '-', 0,
    'B', 0, 'C', 0, '0', 0, 'F', 0, '-', 0, '3', 0, 'B', 0, '1', 0, 'F', 0, 'E', 0,
    'B', 0, '7', 0, '2', 0, '9', 0, '1', 0, '0', 0, '2', 0, '}', 0, 0, 0, 0, 0,
};

TU_VERIFY_STATIC(sizeof(ms_os_20_descriptor) == MS_OS_20_DESC_LEN, "MS OS 2.0 descriptor size");

bool tud_vendor_control_xfer_cb(uint8_t rhport, uint8_t stage, tusb_control_request_t const *request)
{
    if (stage != CONTROL_STAGE_SETUP) {
        return true;
    }
    // wIndex 7: MS_OS_20_DESCRIPTOR_INDEX
    if (request->bRequest == VENDOR_REQUEST_MICROSOFT && request->wIndex == 7) {
        return tud_control_xfer(rhport, request, (void *)(uintptr_t)ms_os_20_descriptor,
                                sizeof(ms_os_20_descriptor));
    }
    return false;
}

// --- Strings ---

static const char *const strings[] = {
    [STR_MANUFACTURER] = "tinyVision.ai Inc.",  // the board's maker, as in its own firmware
    [STR_PRODUCT]      = "pico2-ice-dfu",
    [STR_UART_A]       = "UART A (FPGA pins 9 RX, 11 TX)",
    [STR_UART_B]       = "UART B (FPGA pins 26 RX, 23 TX)",
    [STR_DFU_FLASH]    = "Flash",
    [STR_DFU_CRAM]     = "CRAM",
};

#define MAX_STRING_CHARS 40
static uint16_t string_buffer[1 + MAX_STRING_CHARS];

const uint16_t *tud_descriptor_string_cb(uint8_t index, uint16_t langid)
{
    (void)langid;
    char serial[2 * PICO_UNIQUE_BOARD_ID_SIZE_BYTES + 1];
    const char *s;
    size_t count;

    if (index == STR_LANGID) {
        string_buffer[1] = 0x0409;  // English (US)
        count = 1;
    } else {
        if (index == STR_SERIAL) {
            pico_get_unique_board_id_string(serial, sizeof serial);
            s = serial;
        } else if (index < TU_ARRAY_SIZE(strings) && strings[index] != NULL) {
            s = strings[index];
        } else {
            return NULL;
        }
        count = strlen(s);
        if (count > MAX_STRING_CHARS) {
            count = MAX_STRING_CHARS;
        }
        for (size_t i = 0; i < count; i++) {
            string_buffer[1 + i] = (uint8_t)s[i];
        }
    }
    string_buffer[0] = (uint16_t)((TUSB_DESC_STRING << 8) | (2 * count + 2));
    return string_buffer;
}
