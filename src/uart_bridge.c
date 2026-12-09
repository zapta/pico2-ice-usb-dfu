// SPDX-License-Identifier: MIT OR Apache-2.0

#include "uart_bridge.h"

#include "board.h"
#include "hardware/gpio.h"
#include "hardware/irq.h"
#include "hardware/uart.h"
#include "pico/bootrom.h"
#include "tusb.h"

#define DEFAULT_BAUD        115200
#define BOOTSEL_MAGIC_BAUD  1200

// Bytes from the FPGA wait here until USB takes them. A power of two.
#define RX_BUFFER_SIZE      4096

typedef struct {
    uart_inst_t *uart;
    unsigned tx_pin;
    unsigned rx_pin;
    // Filled by the UART's interrupt, emptied by uart_bridge_task().
    uint8_t rx_buffer[RX_BUFFER_SIZE];
    volatile uint32_t rx_head;  // written by the interrupt
    volatile uint32_t rx_tail;  // written by the task
} bridge_t;

// Bridge N is USB serial port N (CDC instance N, in the configuration
// descriptor's order): UART B first, then UART A (usb_descriptors.c).
static bridge_t bridges[UART_BRIDGE_COUNT] = {
    { .uart = BOARD_UART_B, .tx_pin = BOARD_UART_B_TX_PIN, .rx_pin = BOARD_UART_B_RX_PIN },
    { .uart = BOARD_UART_A, .tx_pin = BOARD_UART_A_TX_PIN, .rx_pin = BOARD_UART_A_RX_PIN },
};

static void receive(bridge_t *b)
{
    while (uart_is_readable(b->uart)) {
        uint8_t c = (uint8_t)uart_get_hw(b->uart)->dr;
        uint32_t head = b->rx_head;
        if (head - b->rx_tail < RX_BUFFER_SIZE) {
            b->rx_buffer[head % RX_BUFFER_SIZE] = c;
            b->rx_head = head + 1;
        }
        // else: the host isn't reading fast enough; the byte is lost.
    }
}

// Each bridge's UART interrupt.
static void bridge0_irq(void) { receive(&bridges[0]); }
static void bridge1_irq(void) { receive(&bridges[1]); }
static const irq_handler_t bridge_irqs[UART_BRIDGE_COUNT] = { bridge0_irq, bridge1_irq };

void uart_bridge_init(void)
{
    for (int i = 0; i < UART_BRIDGE_COUNT; i++) {
        bridge_t *b = &bridges[i];
        uart_init(b->uart, DEFAULT_BAUD);
        uart_set_hw_flow(b->uart, false, false);
        uart_set_fifo_enabled(b->uart, true);
        gpio_set_function(b->tx_pin, UART_FUNCSEL_NUM(b->uart, b->tx_pin));
        gpio_set_function(b->rx_pin, UART_FUNCSEL_NUM(b->uart, b->rx_pin));
        // Idle high while the FPGA isn't driving the line.
        gpio_pull_up(b->rx_pin);

        unsigned irq = UART_IRQ_NUM(b->uart);
        irq_set_exclusive_handler(irq, bridge_irqs[i]);
        irq_set_enabled(irq, true);
        uart_set_irq_enables(b->uart, true, false);
    }
}

static void usb_to_uart(int itf, bridge_t *b)
{
    while (tud_cdc_n_available(itf) && uart_is_writable(b->uart)) {
        uint8_t c;
        if (tud_cdc_n_read(itf, &c, 1) != 1) {
            break;
        }
        uart_get_hw(b->uart)->dr = c;
    }
}

static void uart_to_usb(int itf, bridge_t *b)
{
    uint32_t tail = b->rx_tail;
    uint32_t count = b->rx_head - tail;
    if (count == 0) {
        return;
    }
    // Up to the end of the buffer; the rest goes on the next call.
    uint32_t start = tail % RX_BUFFER_SIZE;
    if (count > RX_BUFFER_SIZE - start) {
        count = RX_BUFFER_SIZE - start;
    }
    uint32_t room = tud_cdc_n_write_available(itf);
    if (count > room) {
        count = room;
    }
    if (count > 0) {
        tud_cdc_n_write(itf, &b->rx_buffer[start], count);
        tud_cdc_n_write_flush(itf);
        b->rx_tail = tail + count;
    }
}

void uart_bridge_task(void)
{
    if (!tud_mounted()) {
        return;
    }
    for (int i = 0; i < UART_BRIDGE_COUNT; i++) {
        usb_to_uart(i, &bridges[i]);
        uart_to_usb(i, &bridges[i]);
    }
}

// --- TinyUSB callbacks ---

void tud_cdc_line_coding_cb(uint8_t itf, cdc_line_coding_t const *coding)
{
    if (itf >= UART_BRIDGE_COUNT) {
        return;
    }
    if (coding->bit_rate == BOOTSEL_MAGIC_BAUD) {
        reset_usb_boot(0, 0);  // doesn't return
    }

    uart_inst_t *uart = bridges[itf].uart;
    uart_set_baudrate(uart, coding->bit_rate);

    unsigned data_bits = coding->data_bits;
    if (data_bits < 5 || data_bits > 8) {
        data_bits = 8;
    }
    unsigned stop_bits = coding->stop_bits == CDC_LINE_CODING_STOP_BITS_2 ? 2 : 1;
    uart_parity_t parity = coding->parity == CDC_LINE_CODING_PARITY_ODD  ? UART_PARITY_ODD
                         : coding->parity == CDC_LINE_CODING_PARITY_EVEN ? UART_PARITY_EVEN
                                                                         : UART_PARITY_NONE;
    uart_set_format(uart, data_bits, stop_bits, parity);
}
