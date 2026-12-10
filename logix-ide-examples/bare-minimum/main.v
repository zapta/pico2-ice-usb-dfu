// Bare minimum design for the pico2-ice: it does nothing yet. The board's
// clock, RGB LED and button are already declared and wired (pinout.pcf), so
// you can start adding your own logic below.
//
// The board also has USB serial ports (UARTs). They aren't declared here, so
// Debug, whose debugger uses the board's UART A, works on this design as
// it is. The serial example shows how to use them.

module main (
  input clk,             // 12 MHz clock.
  output [2:0] rgb_led,  // RGB LED: [0] red, [1] green, [2] blue, lit when 0.
  input button           // Button SW2, 0 while pressed.
);

  // ---------------------------------------------------------------------
  // The RGB LED, held off
  // ---------------------------------------------------------------------

  // Which colors are lit: 1 lights a color. All off until you use them.
  wire red_on = 1'b0;
  wire green_on = 1'b0;
  wire blue_on = 1'b0;

  // The RGB LED is wired to the FPGA's RGB LED driver pads, which only the
  // driver cell, SB_RGBA_DRV, can use. It sinks a small current through each
  // color while its input is 1, lighting it. Its settings: half current mode
  // (CURRENT_MODE "0b1") and the lowest current, 2 mA, on each pad.
`ifdef SYNTHESIZE
  SB_RGBA_DRV #(
    .CURRENT_MODE("0b1"),
    .RGB0_CURRENT("0b000001"),
    .RGB1_CURRENT("0b000001"),
    .RGB2_CURRENT("0b000001")
  ) led_driver (
    .CURREN(1'b1),        // Turn the driver on.
    .RGBLEDEN(1'b1),      // Turn its outputs on.
    .RGB2PWM(red_on),     // Red is on pad RGB2.
    .RGB0PWM(green_on),   // Green is on pad RGB0.
    .RGB1PWM(blue_on),    // Blue is on pad RGB1.
    .RGB2(rgb_led[0]),
    .RGB0(rgb_led[1]),
    .RGB1(rgb_led[2])
  );
`else
  // Simulation only: the simulator has no model of the driver, so this does
  // what it does on the board: a pad goes to 0 (lit) while its color is on.
  assign rgb_led = {!blue_on, !green_on, !red_on};
`endif

  // ---------------------------------------------------------------------
  // Your logic goes here.
  // ---------------------------------------------------------------------

endmodule
