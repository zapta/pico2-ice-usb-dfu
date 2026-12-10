// SPDX-License-Identifier: MIT OR Apache-2.0
//
// Each of D2's colors is dimmed by a PWM channel. The LED is active
// low (its cathodes go to the pins through 1 kOhm resistors), so the
// channels' outputs are inverted: a level of N lights the color for N
// counts of each period, and 0 drives the pin high, fully off. A pin
// that is always driven also stops the glow the pad's default
// pull-down gave the LED when the pins were left as inputs.

#include "status_led.h"

#include "board.h"
#include "hardware/gpio.h"
#include "hardware/pwm.h"

// PWM period: PWM_WRAP + 1 counts of the system clock (150 MHz), about
// 15 kHz, far too fast to flicker.
#define PWM_WRAP 9999u

// The levels, in counts out of PWM_WRAP + 1 (100 is 1% of the time).
// Green and blue get more, since with the same resistor and their
// higher forward voltage they get less current than red: these look
// about as bright as each other. Change them here.
#define LEVEL_RED   100u
#define LEVEL_GREEN 150u
#define LEVEL_BLUE  300u

typedef struct {
    uint16_t red, green, blue;
} color_t;

static const color_t OFF   = {0, 0, 0};
static const color_t AMBER = {LEVEL_RED, LEVEL_GREEN / 3, 0};
static const color_t GREEN = {0, LEVEL_GREEN, 0};
static const color_t BLUE  = {0, 0, LEVEL_BLUE};
static const color_t RED   = {LEVEL_RED, 0, 0};

static bool host;
static bool busy;
static bool error;

static void show(color_t c)
{
    pwm_set_gpio_level(BOARD_LED_RED_PIN, c.red);
    pwm_set_gpio_level(BOARD_LED_GREEN_PIN, c.green);
    pwm_set_gpio_level(BOARD_LED_BLUE_PIN, c.blue);
}

// The color for the current state: busy comes first, since a download
// is what the user is waiting for, then a failed download, then
// whether a computer is connected.
static void update(void)
{
    if (busy) {
        show(BLUE);
    } else if (error) {
        show(RED);
    } else if (host) {
        show(GREEN);
    } else {
        show(AMBER);
    }
}

static void init_pin(uint pin)
{
    gpio_disable_pulls(pin);
    pwm_set_gpio_level(pin, 0);
    gpio_set_function(pin, GPIO_FUNC_PWM);
    gpio_set_outover(pin, GPIO_OVERRIDE_INVERT);  // active low
}

void status_led_init(void)
{
    static const uint pins[] = {BOARD_LED_RED_PIN, BOARD_LED_GREEN_PIN, BOARD_LED_BLUE_PIN};

    show(OFF);
    for (unsigned i = 0; i < sizeof pins / sizeof pins[0]; i++) {
        pwm_config config = pwm_get_default_config();
        pwm_config_set_wrap(&config, PWM_WRAP);
        // A slice shared by two pins (red and green) is set up twice,
        // the same way, which is harmless.
        pwm_init(pwm_gpio_to_slice_num(pins[i]), &config, true);
        init_pin(pins[i]);
    }
    update();
}

void status_led_set_host(bool connected)
{
    host = connected;
    update();
}

void status_led_set_busy(bool b)
{
    busy = b;
    update();
}

void status_led_set_error(bool failed)
{
    error = failed;
    update();
}
